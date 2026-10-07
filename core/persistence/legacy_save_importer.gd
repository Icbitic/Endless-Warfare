class_name LegacySaveImporter
extends RefCounted

# Read only the known prototype data schema. Never instantiate saved scene paths.
static func import_game(directory: String, registry: ContentRegistry = null) -> Dictionary:
	var file = FileAccess.open(directory.path_join("saven.ews"), FileAccess.READ)
	if not file:
		return SaveService.failure(FileAccess.get_open_error(), "Legacy save not found")
	if file.get_length() > SaveService.MAX_FILE_BYTES:
		return SaveService.failure(ERR_FILE_CORRUPT, "Legacy save too large")
	var data = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy save")
	var world_data: Dictionary = {}
	var camera: Dictionary = {}
	for record in data.values():
		if not record is Dictionary:
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy record")
		if record.has("chunks_data"):
			if not world_data.is_empty() or not record.chunks_data is Dictionary:
				return SaveService.failure(ERR_FILE_UNRECOGNIZED, "Legacy save must contain one map")
			world_data = record.chunks_data
		if str(record.get("filename", "")).to_lower().ends_with("camera.tscn"):
			var position = _vector(record.get("position", "(0, 0)"), 2)
			var zoom = _vector(record.get("zoom", "(0.5, 0.5)"), 2)
			if position.size() != 2 or zoom.size() != 2:
				return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy camera")
			if zoom[0] > 0 and zoom[0] < 1:
				zoom = [1.0 / zoom[0], 1.0 / zoom[1]]
			camera = {"position": position, "zoom": zoom}
	var size = world_data.get("map_size")
	if not SaveService.integer(size, 1, WorldTypes.MAX_WORLD_SIZE):
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy world size")
	var world = WorldData.new(int(size), 0)
	world.notifications_enabled = false
	var terrain = world_data.get("terrian")
	if not terrain is Array or terrain.size() != size:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy terrain")
	for x in range(int(size)):
		if not terrain[x] is Array or terrain[x].size() != size:
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy terrain column")
		for y in range(int(size)):
			if not SaveService.integer(terrain[x][y], 0, 1):
				return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy tile")
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, int(terrain[x][y]))
	var objects = world_data.get("objects", {})
	if not objects is Dictionary:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy objects")
	for key in objects:
		var pos = _vector(key, 3)
		if pos.size() != 3 or not SaveService.integer(objects[key], -1, 13):
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy object")
		if world.set_cell(int(pos[0]), int(pos[1]), int(pos[2]), int(objects[key])) != OK:
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid legacy object position or layer")
	world.notifications_enabled = true
	return SaveService.decode({"format": SaveService.FORMAT, "version": 1, "world": world.snapshot(), "camera": camera, "tick": 0}, registry)

static func _vector(value, dimensions: int) -> Array:
	if not value is String or not value.begins_with("(") or not value.ends_with(")"):
		return []
	var parts = value.substr(1, value.length() - 2).split(",")
	if parts.size() != dimensions:
		return []
	var result = []
	for part in parts:
		if not part.strip_edges().is_valid_float():
			return []
		result.append(part.to_float())
	return result
