class_name SaveService
extends RefCounted

const FORMAT = "endless-warfare-colony"
const VERSION = 2
const FILE_NAME = "world.json"
const MAX_FILE_BYTES = 256 * 1024 * 1024

static func save_game(directory: String, world: WorldData, camera: Dictionary, tick: int, paused: bool = false) -> Error:
	var error = DirAccess.make_dir_recursive_absolute(directory)
	if error != OK:
		return error
	var path = directory.path_join(FILE_NAME)
	var temporary = path + ".tmp"
	var file = FileAccess.open(temporary, FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	var document = encode(world, camera, tick, paused)
	file.store_string(JSON.stringify(document, "", false))
	file.flush()
	error = file.get_error()
	file.close()
	if error != OK:
		return error
	# Rename on the same filesystem; retain the previous successful generation.
	if FileAccess.file_exists(path):
		error = DirAccess.copy_absolute(path, path + ".bak")
		if error != OK:
			return error
	return DirAccess.rename_absolute(temporary, path)

static func encode(world: WorldData, camera: Dictionary = {}, tick: int = 0, paused: bool = false) -> Dictionary:
	return {"format": FORMAT, "version": VERSION, "world": world.snapshot(), "camera": camera, "tick": tick, "paused": paused, "content_ids": world.content.id_table(), "mods": world.content.profile(), "mod_state": world.mod_state.snapshot()}

static func load_game(directory: String, registry: ContentRegistry = null) -> Dictionary:
	var path = directory.path_join(FILE_NAME)
	var file = FileAccess.open(path, FileAccess.READ)
	if not file:
		return failure(FileAccess.get_open_error(), "Cannot open save: " + path)
	if file.get_length() > MAX_FILE_BYTES:
		return failure(ERR_FILE_CORRUPT, "Save exceeds the supported size")
	var parser = JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return failure(ERR_FILE_CORRUPT, "Malformed save JSON")
	return decode(parser.data, registry)

static func decode(document, registry: ContentRegistry = null) -> Dictionary:
	if not document is Dictionary or document.get("format") != FORMAT:
		return failure(ERR_FILE_UNRECOGNIZED, "Unrecognized save format")
	if not integer(document.get("version"), 1, VERSION):
		return failure(ERR_FILE_UNRECOGNIZED, "Unsupported save version")
	if registry == null:
		registry = ContentRegistry.built_in()
	var mapping: Array[int] = []
	var saved_owners = {"core": true}
	if document.version == 1:
		for tile in range(TileCatalog.DEFINITIONS.size()):
			mapping.append(tile)
	else:
		var compatibility = check_mods(document.get("mods"), registry)
		if compatibility.error != OK:
			return compatibility
		for mod in document.mods:
			saved_owners[mod.id] = true
		var ids = document.get("content_ids")
		# Appended core definitions must not invalidate an older content table.
		if not ids is Array or ids.size() < TileCatalog.LEGACY_CORE_COUNT or ids.size() > ContentRegistry.MAX_DEFINITIONS:
			return failure(ERR_FILE_CORRUPT, "Invalid content ID table")
		var seen = {}
		for id in ids:
			if not ModData.content_id(id) or seen.has(id):
				return failure(ERR_FILE_CORRUPT, "Invalid/duplicate content ID")
			if not saved_owners.has(id.split(":")[0]):
				return failure(ERR_FILE_CORRUPT, "Content owner missing from saved mod profile")
			seen[id] = true
			var tile = registry.resolve(id)
			if tile < 0:
				return failure(ERR_DOES_NOT_EXIST, "Missing content definition: " + id)
			mapping.append(tile)
	var data = document.get("world")
	if not data is Dictionary or not integer(data.get("size"), 1, WorldTypes.MAX_WORLD_SIZE) or not integer(data.get("seed"), 0, 2147483647):
		return failure(ERR_FILE_CORRUPT, "Invalid world metadata")
	var world = WorldData.new(int(data.size), int(data.seed), registry)
	var generation: Variant = data.get("generation", {})
	if not TerrainGenerationProfile.valid_metadata(generation, world.map_size):
		return failure(ERR_FILE_CORRUPT, "Invalid generation metadata")
	if not generation.is_empty():
		# JSON decodes integral fields as floats. Restore their canonical types so
		# in-memory snapshots compare identically before and after a save/load.
		world.generation_info = {"version": int(generation.version), "profile": TerrainGenerationProfile.from_dictionary(generation.profile).snapshot(), "start": [int(generation.start[0]), int(generation.start[1])]}
	var records = data.get("chunks")
	var max_chunks = ceili(float(world.map_size) / WorldTypes.CHUNK_SIZE)
	if not records is Array or records.size() > max_chunks * max_chunks:
		return failure(ERR_FILE_CORRUPT, "Invalid chunk count")
	for record in records:
		if not record is Dictionary or not pair(record.get("coords"), 0, max_chunks - 1, true):
			return failure(ERR_FILE_CORRUPT, "Invalid chunk coordinate")
		var coords = Vector2i(record.coords[0], record.coords[1])
		if world.chunks.has(coords):
			return failure(ERR_FILE_CORRUPT, "Duplicate chunk")
		var chunk = WorldChunkData.new()
		var terrain = record.get("terrain")
		if not terrain is Array or terrain.size() != WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE:
			return failure(ERR_FILE_CORRUPT, "Invalid terrain array")
		for i in range(terrain.size()):
			if not integer(terrain[i], 0, mapping.size() - 1) or registry.layer_for(mapping[int(terrain[i])]) != 0:
				return failure(ERR_FILE_CORRUPT, "Invalid terrain ID")
			chunk.terrain[i] = mapping[int(terrain[i])]
		var objects = record.get("objects")
		if not objects is Array or objects.size() > WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE * 5:
			return failure(ERR_FILE_CORRUPT, "Invalid object array")
		for object in objects:
			if not object is Array or object.size() != 4:
				return failure(ERR_FILE_CORRUPT, "Invalid object record")
			if not integer(object[0], 0, 31) or not integer(object[1], 0, 31) or not integer(object[2], 1, 5) or not integer(object[3], 0, mapping.size() - 1):
				return failure(ERR_FILE_CORRUPT, "Invalid object values")
			var pos = Vector3i(object[0], object[1], object[2])
			if chunk.objects.has(pos) or registry.layer_for(mapping[int(object[3])]) != pos.z or not world.contains(coords * WorldTypes.CHUNK_SIZE + Vector2i(pos.x, pos.y)):
				return failure(ERR_FILE_CORRUPT, "Invalid object layer or position")
			chunk.objects[pos] = mapping[int(object[3])]
		world.chunks[coords] = chunk
	if document.version == VERSION:
		var state_error = world.mod_state.restore(document.get("mod_state"), world)
		if state_error != OK:
			return failure(state_error, "Invalid or incompatible mod state")
		for key in document.mod_state.systems:
			if not saved_owners.has(key.split(":")[0]):
				return failure(ERR_FILE_CORRUPT, "State owner missing from saved mod profile")
	var camera = document.get("camera", {})
	if not camera is Dictionary or (not camera.is_empty() and (not pair(camera.get("position"), -32768, 32768) or not pair(camera.get("zoom"), 0.25, 16))):
		return failure(ERR_FILE_CORRUPT, "Invalid camera state")
	if not integer(document.get("tick", 0), 0, 9007199254740991):
		return failure(ERR_FILE_CORRUPT, "Invalid simulation tick")
	if not document.get("paused", false) is bool:
		return failure(ERR_FILE_CORRUPT, "Invalid pause state")
	return {"error": OK, "world": world, "camera": camera, "tick": int(document.get("tick", 0)), "paused": document.get("paused", false)}

static func check_mods(saved: Variant, registry: ContentRegistry) -> Dictionary:
	if not saved is Array or saved.size() > 256:
		return failure(ERR_FILE_CORRUPT, "Invalid mod list")
	var active = {}
	for mod in registry.profile():
		active[mod.id] = mod
	var seen = {}
	for mod in saved:
		if not mod is Dictionary or mod.size() != 6 or not ModData.identifier(mod.get("id")) or seen.has(mod.id) or mod.get("kind") not in ["content", "code"]:
			return failure(ERR_FILE_CORRUPT, "Invalid saved mod manifest")
		if not mod.get("version") is String or mod.version.is_empty() or not mod.get("hash") is String or mod.hash.length() != 64 or not mod.hash.is_valid_hex_number(false):
			return failure(ERR_FILE_CORRUPT, "Invalid saved mod version/hash")
		seen[mod.id] = true
		if not active.has(mod.id):
			return failure(ERR_DOES_NOT_EXIST, "Save requires mod: " + mod.id)
		var current: Dictionary = active[mod.id]
		if mod.kind != current.kind or mod.get("content_schema") != current.content_schema:
			return failure(ERR_UNAVAILABLE, "Incompatible mod schema: " + mod.id)
		# Data-only updates retain stable definitions. Code/state changes require an
		# explicit future migration API; do not silently reinterpret saved state.
		if mod.kind == "code" and (mod.get("hash") != current.hash or mod.get("scripting_api") != current.scripting_api):
			return failure(ERR_UNAVAILABLE, "Code mod changed since this save: " + mod.id)
	return {"error": OK}

static func integer(value, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value)) and value >= minimum and value <= maximum

static func pair(value, minimum: float, maximum: float, integral: bool = false) -> bool:
	if not value is Array or value.size() != 2:
		return false
	for number in value:
		if not (number is int or number is float) or not is_finite(float(number)) or number < minimum or number > maximum or (integral and number != floor(number)):
			return false
	return true

static func failure(error: Error, message: String) -> Dictionary:
	return {"error": error, "message": message}
