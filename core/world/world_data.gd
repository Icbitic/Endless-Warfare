class_name WorldData
extends RefCounted

# Simulation state never owns nodes, resources loaded from disk, or autoloads.
signal cells_changed(positions: Array[Vector2i])
signal chunk_changed(coords: Vector2i)

var map_size: int
# A generated finite island keeps its full elevation survey, including the
# sea between sparse chunks. Shared read-only by render jobs, never serialized.
var island_survey = PackedFloat32Array()
# A finite preview alone needs to join the open sea outside its bounds.
var island_shelf = PackedFloat32Array()
var world_seed: int
var generation_info: Dictionary = {}
var pages = MapPages.new()
var map_summary = WorldMapSummary.new()
var content: ContentCatalog
var revision: int = 0
var chunks: Dictionary[Vector2i, WorldChunkData] = {}
var notifications_enabled: bool = true
var climate_enabled: bool = false
var climate_offset = Vector2i.ZERO
var climate_seed: int
var _batch_depth: int = 0
var _pending_changes: Dictionary[Vector2i, bool] = {}

func is_streamed() -> bool:
	return generation_info.has("streaming")

func is_ocean() -> bool:
	return map_size == 0

func clip_area(area: Rect2i) -> Rect2i:
	var limit = WorldTypes.OCEAN_COORD_LIMIT
	return area.intersection(Rect2i(-limit, -WorldGeography.HALF_HEIGHT, limit * 2 + 1, WorldGeography.HALF_HEIGHT * 2)) if is_ocean() else area.intersection(Rect2i(0, 0, map_size, map_size))

func valid_position(value: Variant) -> bool:
	return WorldGeography.valid_cell(value) if is_ocean() else DataChecks.pair(value,0,map_size-1,true)

func is_area_loaded(area: Rect2i) -> bool:
	if not is_streamed():
		return true
	area = clip_area(area)
	if not area.has_area():
		return true
	var first = chunk_at(area.position)
	var last = chunk_at(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			if not chunks.has(Vector2i(x, y)):
				return false
	return true

func install_chunk(coords: Vector2i, chunk: WorldChunkData) -> void:
	chunks[coords] = chunk
	revision += 1
	chunk_changed.emit(coords)

func unload_chunk(coords: Vector2i) -> void:
	if not chunks.has(coords):
		return
	chunks.erase(coords)
	revision += 1
	chunk_changed.emit(coords)

func _init(size: int = 256, seed_value: int = 1, registry: ContentCatalog = null):
	map_size = 0 if size == 0 else clampi(size, 1, WorldTypes.MAX_WORLD_SIZE)
	climate_enabled = size == 0
	world_seed = seed_value
	climate_seed = seed_value
	content = registry if registry else ContentCatalog.built_in()

func contains(pos: Vector2i) -> bool:
	if is_ocean():
		return absi(pos.x) <= WorldTypes.OCEAN_COORD_LIMIT and pos.y >= -WorldGeography.HALF_HEIGHT and pos.y < WorldGeography.HALF_HEIGHT
	return pos.x >= 0 and pos.y >= 0 and pos.x < map_size and pos.y < map_size

static func chunk_at(pos: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(pos.x, WorldTypes.CHUNK_SIZE), WorldTypes.floor_div(pos.y, WorldTypes.CHUNK_SIZE))

func chunk_rect(coords: Vector2i) -> Rect2i:
	return clip_area(Rect2i(coords * WorldTypes.CHUNK_SIZE, Vector2i.ONE * WorldTypes.CHUNK_SIZE))

func elevation_at(pos: Vector2i) -> float:
	var coords = chunk_at(pos)
	if not chunks.has(coords) or chunks[coords].elevation.is_empty():
		return -1.0 if get_cell(pos.x, pos.y, 0) == WorldTypes.Tile.WATER else 1.0
	var local = pos - coords * WorldTypes.CHUNK_SIZE
	return chunks[coords].elevation[local.y * WorldTypes.CHUNK_SIZE + local.x]

func get_cell(x: int, y: int, layer: int) -> int:
	var pos = Vector2i(x, y)
	if not contains(pos):
		return -1
	var coords = chunk_at(pos)
	if not chunks.has(coords):
		return WorldTypes.Tile.WATER if layer == WorldTypes.Layer.TERRAIN else -1
	return chunks[coords].get_cell(pos - coords * WorldTypes.CHUNK_SIZE, layer)

func set_cell(x: int, y: int, layer: int, tile: int) -> Error:
	var pos = Vector2i(x, y)
	if not contains(pos) or layer < 0 or layer >= WorldTypes.LAYER_COUNT:
		return ERR_INVALID_PARAMETER
	if tile == -1:
		if layer == WorldTypes.Layer.TERRAIN:
			return ERR_INVALID_PARAMETER
	elif content.layer_for(tile) != layer:
		return ERR_INVALID_PARAMETER
	# Reads and writes concern the same cell. Resolve its chunk once, including
	# the loaded check for streamed worlds and the default of an empty chunk.
	var coords = chunk_at(pos)
	var local = pos - coords * WorldTypes.CHUNK_SIZE
	var chunk: WorldChunkData = chunks.get(coords)
	if not chunk and is_streamed():
		return ERR_UNAVAILABLE
	var previous = chunk.get_cell(local, layer) if chunk else (WorldTypes.Tile.WATER if layer == WorldTypes.Layer.TERRAIN else -1)
	if previous == tile:
		if _batch_depth == 0:
			_flush_changes()
		return OK
	if not chunk:
		chunk = WorldChunkData.new()
		chunks[coords] = chunk
	chunk.set_cell(local, layer, tile)
	revision += 1
	if notifications_enabled:
		_pending_changes[pos] = true
		if _batch_depth == 0:
			_flush_changes()
	return OK

func has_cell(x: int, y: int, layer: int) -> bool:
	return get_cell(x, y, layer) != -1

func is_walkable(pos: Vector2i) -> bool:
	var terrain = get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN)
	if not content.has_flag(terrain, ContentCatalog.Flag.WALKABLE):
		var path = get_cell(pos.x, pos.y, WorldTypes.Layer.PATH)
		if not content.has_flag(terrain, ContentCatalog.Flag.SUPPORTS_BRIDGES) or not content.has_flag(path, ContentCatalog.Flag.SPANS_WATER) or not content.has_flag(path, ContentCatalog.Flag.WALKABLE):
			return false
	for layer in range(1, WorldTypes.LAYER_COUNT):
		if content.has_flag(get_cell(pos.x, pos.y, layer), ContentCatalog.Flag.BLOCKS_MOVEMENT):
			return false
	return true

func is_clear(x: int, y: int) -> bool:
	for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT + 1):
		if has_cell(x, y, layer):
			return false
	return true

func begin_batch():
	_batch_depth += 1

func end_batch():
	assert(_batch_depth > 0)
	_batch_depth -= 1
	if _batch_depth == 0:
		_flush_changes()

func _flush_changes():
	if not _pending_changes.is_empty():
		var positions: Array[Vector2i] = []
		positions.assign(_pending_changes.keys())
		_pending_changes.clear()
		cells_changed.emit(positions)

func snapshot() -> Dictionary:
	var records = []
	var coordinates = chunks.keys()
	coordinates.sort_custom(func(a: Vector2i, b: Vector2i): return a.y < b.y or a.y == b.y and a.x < b.x)
	for coords in coordinates:
		records.append(chunks[coords].snapshot(coords))
	var result = {"size": map_size, "seed": world_seed, "chunks": records}
	if not generation_info.is_empty():
		result["generation"] = generation_info.duplicate(true)
	return result

func water_survey() -> PackedFloat32Array:
	return island_survey if island_shelf.is_empty() else island_shelf

func capture_region(center: Vector2i) -> WorldData:
	# Workers own independent containers copied on the main thread before edits.
	# No worker reads the live terrain or sparse overlay dictionaries.
	var copy = WorldData.new(map_size, world_seed, content)
	copy.island_survey = island_survey
	copy.island_shelf = island_shelf
	copy.climate_enabled = climate_enabled
	copy.climate_offset = climate_offset
	copy.climate_seed = climate_seed
	copy.notifications_enabled = false
	for y in range(center.y - 1, center.y + 2):
		for x in range(center.x - 1, center.x + 2):
			var coords = Vector2i(x, y)
			if chunks.has(coords):
				var chunk = WorldChunkData.new()
				chunk.terrain = chunks[coords].terrain.duplicate()
				chunk.elevation = chunks[coords].elevation.duplicate()
				chunk.landform_height = chunks[coords].landform_height.duplicate()
				chunk.water_bodies = chunks[coords].water_bodies.duplicate()
				chunk.settlement = chunks[coords].settlement.duplicate()
				chunk.objects = chunks[coords].objects.duplicate()
				copy.chunks[coords] = chunk
	return copy
