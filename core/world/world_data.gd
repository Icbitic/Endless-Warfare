class_name WorldData
extends RefCounted

# Simulation state never owns nodes, resources loaded from disk, or autoloads.
signal cells_changed(positions: Array[Vector2i])
signal edits_changed(records: Array)
signal region_loaded(coords: Vector2i)
signal region_unloaded(coords: Vector2i)
signal chunk_changed(coords: Vector2i)

var map_size: int
var world_seed: int
var generation_info: Dictionary = {}
var content: ContentCatalog
var revision: int = 0
var chunks: Dictionary[Vector2i, WorldChunkData] = {}
var notifications_enabled: bool = true
var _batch_depth: int = 0
var _pending_changes: Dictionary[Vector2i, bool] = {}
var _pending_edits: Dictionary[Vector3i, int] = {}
var regions: Dictionary = {}
var _terrain_edits: Dictionary[Vector3i, int] = {}
var _region_edits: Dictionary = {}

func is_procedural() -> bool:
	return generation_info.has("streaming")

func is_ocean() -> bool:
	return map_size == 0

func clip_area(area: Rect2i) -> Rect2i:
	var limit = WorldTypes.OCEAN_COORD_LIMIT
	return area.intersection(Rect2i(-limit, -limit, limit * 2 + 1, limit * 2 + 1)) if is_ocean() else area.intersection(Rect2i(0, 0, map_size, map_size))

func valid_position(value: Variant) -> bool:
	return DataChecks.pair(value, -WorldTypes.OCEAN_COORD_LIMIT if is_ocean() else 0,
		WorldTypes.OCEAN_COORD_LIMIT if is_ocean() else map_size - 1, true)

func is_area_loaded(area: Rect2i) -> bool:
	if not is_procedural():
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

func edit_snapshot() -> Array:
	var positions = _terrain_edits.keys()
	positions.sort_custom(func(a: Vector3i, b: Vector3i): return a.y < b.y or a.y == b.y and (a.x < b.x or a.x == b.x and a.z < b.z))
	var result = []
	for position in positions:
		result.append([position.x, position.y, position.z, _terrain_edits[position]])
	return result

func retain_cell(position: Vector2i, layer: int) -> Error:
	if not contains(position) or layer < 0 or layer > WorldTypes.Layer.PLANT:
		return ERR_INVALID_PARAMETER
	if not is_procedural():
		return OK
	var error = _record_edit(position, layer, get_cell(position.x, position.y, layer))
	if _batch_depth == 0:
		_flush_changes()
	return error

func can_record_edits(addresses: Array) -> bool:
	if not is_procedural():
		return true
	var additional = {}
	for address in addresses:
		if not _terrain_edits.has(address):
			additional[address] = true
	return _terrain_edits.size() + additional.size() <= ProceduralTerrain.MAX_EDITS

func _record_edit(position: Vector2i, layer: int, tile: int) -> Error:
	var address = Vector3i(position.x, position.y, layer)
	if not _terrain_edits.has(address) and _terrain_edits.size() >= ProceduralTerrain.MAX_EDITS:
		return ERR_OUT_OF_MEMORY
	if _terrain_edits.has(address) and _terrain_edits[address] == tile:
		return OK
	_terrain_edits[address] = tile
	var region = ProceduralTerrain.region_at(position)
	if not _region_edits.has(region):
		_region_edits[region] = {}
	_region_edits[region][address] = tile
	if notifications_enabled:
		_pending_edits[address] = tile
	return OK

func install_region(coords: Vector2i, generated: Dictionary) -> void:
	assert(is_procedural() and generated.error == OK and not regions.has(coords))
	var installed: Array[Vector2i] = []
	for chunk_coords in generated.chunks:
		chunks[chunk_coords] = generated.chunks[chunk_coords]
		installed.append(chunk_coords)
	for position in _region_edits.get(coords, {}):
		var chunk_coords = chunk_at(Vector2i(position.x, position.y))
		if not chunks.has(chunk_coords):
			chunks[chunk_coords] = WorldChunkData.new()
			installed.append(chunk_coords)
		chunks[chunk_coords].set_cell(Vector2i(position.x, position.y) - chunk_coords * WorldTypes.CHUNK_SIZE, position.z, _terrain_edits[position])
	regions[coords] = {"chunks": installed, "geography": generated.geography}
	region_loaded.emit(coords)

func unload_region(coords: Vector2i) -> void:
	if not regions.has(coords):
		return
	for chunk_coords in regions[coords].chunks:
		chunks.erase(chunk_coords)
	regions.erase(coords)
	region_unloaded.emit(coords)

func install_chunk(coords: Vector2i, chunk: WorldChunkData) -> void:
	chunks[coords] = chunk
	var region = ProceduralTerrain.region_at(coords * WorldTypes.CHUNK_SIZE)
	if not regions.has(region):
		regions[region] = {"chunks": [], "geography": {}}
	if not regions[region].chunks.has(coords):
		regions[region].chunks.append(coords)
	revision += 1
	chunk_changed.emit(coords)

func unload_chunk(coords: Vector2i) -> void:
	if not chunks.has(coords):
		return
	chunks.erase(coords)
	var region = ProceduralTerrain.region_at(coords * WorldTypes.CHUNK_SIZE)
	if regions.has(region):
		regions[region].chunks.erase(coords)
		if regions[region].chunks.is_empty():
			regions.erase(region)
	# Clients retain only the subscribed working set, never a world save.
	for address in _region_edits.get(region, {}).keys():
		if chunk_at(Vector2i(address.x, address.y)) == coords:
			_terrain_edits.erase(address)
			_region_edits[region].erase(address)
	chunk_changed.emit(coords)

func _init(size: int = 256, seed_value: int = 1, registry: ContentCatalog = null):
	map_size = 0 if size == 0 else clampi(size, 1, WorldTypes.MAX_WORLD_SIZE)
	world_seed = seed_value
	content = registry if registry else ContentCatalog.built_in()

func contains(pos: Vector2i) -> bool:
	if is_ocean():
		return absi(pos.x) <= WorldTypes.OCEAN_COORD_LIMIT and absi(pos.y) <= WorldTypes.OCEAN_COORD_LIMIT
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
		if is_procedural():
			var address = Vector3i(x, y, layer)
			if _terrain_edits.has(address):
				return _terrain_edits[address]
		return WorldTypes.Tile.WATER if layer == WorldTypes.Layer.TERRAIN else -1
	return chunks[coords].get_cell(pos - coords * WorldTypes.CHUNK_SIZE, layer)

func set_cell(x: int, y: int, layer: int, tile: int) -> Error:
	var pos = Vector2i(x, y)
	if not contains(pos) or layer < 0 or layer > WorldTypes.Layer.PLANT:
		return ERR_INVALID_PARAMETER
	if tile == -1:
		if layer == WorldTypes.Layer.TERRAIN:
			return ERR_INVALID_PARAMETER
	elif content.layer_for(tile) != layer:
		return ERR_INVALID_PARAMETER
	var previous = get_cell(x, y, layer)
	if is_procedural():
		var edit_error = _record_edit(pos, layer, tile)
		if edit_error != OK:
			return edit_error
	if previous == tile:
		if _batch_depth == 0:
			_flush_changes()
		return OK
	var coords = chunk_at(pos)
	if not chunks.has(coords) and (not is_procedural() or is_area_loaded(Rect2i(pos, Vector2i.ONE))):
		chunks[coords] = WorldChunkData.new()
	if chunks.has(coords):
		chunks[coords].set_cell(pos - coords * WorldTypes.CHUNK_SIZE, layer, tile)
		if is_procedural() and regions.has(ProceduralTerrain.region_at(pos)) and not regions[ProceduralTerrain.region_at(pos)].chunks.has(coords):
			regions[ProceduralTerrain.region_at(pos)].chunks.append(coords)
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
	if not content.flag(terrain, "walkable"):
		var path = get_cell(pos.x, pos.y, WorldTypes.Layer.PATH)
		if not content.flag(terrain, "supports_bridges") or not content.flag(path, "spans_water") or not content.flag(path, "walkable"):
			return false
	for layer in range(1, 6):
		if content.flag(get_cell(pos.x, pos.y, layer), "blocks_movement"):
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
	if not _pending_edits.is_empty():
		var records = []
		for address in _pending_edits:
			records.append([address.x, address.y, address.z, _pending_edits[address]])
		_pending_edits.clear()
		edits_changed.emit(records)

func snapshot() -> Dictionary:
	var records = []
	var coordinates = [] if is_procedural() else chunks.keys()
	coordinates.sort_custom(func(a: Vector2i, b: Vector2i): return a.y * WorldTypes.MAX_WORLD_SIZE + a.x < b.y * WorldTypes.MAX_WORLD_SIZE + b.x)
	for coords in coordinates:
		records.append(chunks[coords].snapshot(coords))
	var result = {"size": map_size, "seed": world_seed, "chunks": records}
	if is_procedural():
		result.chunks = []
		result.edits = edit_snapshot()
	if not generation_info.is_empty():
		result["generation"] = generation_info.duplicate(true)
	return result

func capture_region(center: Vector2i) -> WorldData:
	# Workers own independent containers copied on the main thread before edits.
	# No worker reads the live terrain or sparse overlay dictionaries.
	var copy = WorldData.new(map_size, world_seed, content)
	copy.notifications_enabled = false
	for y in range(center.y - 1, center.y + 2):
		for x in range(center.x - 1, center.x + 2):
			var coords = Vector2i(x, y)
			if chunks.has(coords):
				var chunk = WorldChunkData.new()
				chunk.terrain = chunks[coords].terrain.duplicate()
				chunk.elevation = chunks[coords].elevation.duplicate()
				chunk.water_bodies = chunks[coords].water_bodies.duplicate()
				chunk.objects = chunks[coords].objects.duplicate()
				copy.chunks[coords] = chunk
	return copy
