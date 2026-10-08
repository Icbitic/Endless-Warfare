class_name WorldData
extends RefCounted

# Simulation state never owns nodes, resources loaded from disk, or autoloads.
signal cells_changed(positions: Array[Vector2i])

var map_size: int
var world_seed: int
var generation_info: Dictionary = {}
var content: ContentRegistry
var mod_state = ModStateStore.new()
var revision: int = 0
var chunks: Dictionary[Vector2i, WorldChunkData] = {}
var notifications_enabled: bool = true
var _batch_depth: int = 0
var _pending_changes: Dictionary[Vector2i, bool] = {}

func _init(size: int = 256, seed_value: int = 1, registry: ContentRegistry = null):
	map_size = clampi(size, 1, WorldTypes.MAX_WORLD_SIZE)
	world_seed = seed_value
	content = registry if registry else ContentRegistry.built_in()

func contains(pos: Vector2i) -> bool:
	return pos.x >= 0 and pos.y >= 0 and pos.x < map_size and pos.y < map_size

static func chunk_at(pos: Vector2i) -> Vector2i:
	return Vector2i(floori(float(pos.x) / WorldTypes.CHUNK_SIZE), floori(float(pos.y) / WorldTypes.CHUNK_SIZE))

func chunk_rect(coords: Vector2i) -> Rect2i:
	return Rect2i(coords * WorldTypes.CHUNK_SIZE, Vector2i.ONE * WorldTypes.CHUNK_SIZE).intersection(Rect2i(0, 0, map_size, map_size))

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
	if not contains(pos) or layer < 0 or layer > WorldTypes.Layer.PLANT:
		return ERR_INVALID_PARAMETER
	if tile == -1:
		if layer == WorldTypes.Layer.TERRAIN:
			return ERR_INVALID_PARAMETER
	elif content.layer_for(tile) != layer:
		return ERR_INVALID_PARAMETER
	if get_cell(x, y, layer) == tile:
		return OK
	var coords = chunk_at(pos)
	if not chunks.has(coords):
		chunks[coords] = WorldChunkData.new()
	chunks[coords].set_cell(pos - coords * WorldTypes.CHUNK_SIZE, layer, tile)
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
	if _pending_changes.is_empty():
		return
	var positions: Array[Vector2i] = []
	positions.assign(_pending_changes.keys())
	_pending_changes.clear()
	cells_changed.emit(positions)

func snapshot() -> Dictionary:
	var records = []
	var coordinates = chunks.keys()
	coordinates.sort_custom(func(a: Vector2i, b: Vector2i): return a.y * WorldTypes.MAX_WORLD_SIZE + a.x < b.y * WorldTypes.MAX_WORLD_SIZE + b.x)
	for coords in coordinates:
		records.append(chunks[coords].snapshot(coords))
	var result = {"size": map_size, "seed": world_seed, "chunks": records}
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
				chunk.objects = chunks[coords].objects.duplicate()
				copy.chunks[coords] = chunk
	return copy
