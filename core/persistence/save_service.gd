class_name SaveService
extends RefCounted

const FORMAT = "endless-warfare-colony"
const VERSION = 2
# The document codec remains version 2 for network/legacy compatibility.
# Disk storage has its own independently versioned transactional schema.
const FILE_NAME = "world.ewdb"
const LEGACY_FILE_NAME = "world.json"
const MAX_FILE_BYTES = 256 * 1024 * 1024

static func exists(directory: String) -> bool:
	for name in [FILE_NAME, FILE_NAME + ".bak", LEGACY_FILE_NAME, LEGACY_FILE_NAME + ".bak", "saven.ews"]:
		if FileAccess.file_exists(directory.path_join(name)):
			return true
	return false

# Blocking tool/test API. Interactive saves use SaveCoordinator instead.
static func save_game(directory: String, world: WorldData, camera: Dictionary, tick: int, paused: bool = false, expected_token: Dictionary = {}) -> Error:
	var store = SaveDatabase.new()
	var capture = SaveCapture.new().capture(world, camera, tick, paused)
	return store.write(directory, capture, expected_token).error

static func encode(world: WorldData, camera: Dictionary = {}, tick: int = 0, paused: bool = false) -> Dictionary:
	return {"format": FORMAT, "version": VERSION, "world": world.snapshot(), "camera": camera, "tick": tick, "paused": paused, "content_ids": world.content.id_table(), "mods": world.content.profile(), "mod_state": world.mod_state.snapshot()}

static func load_game(directory: String, registry: ContentRegistry = null) -> Dictionary:
	if registry == null:
		registry = ContentRegistry.built_in()
	if FileAccess.file_exists(directory.path_join(FILE_NAME)) or FileAccess.file_exists(directory.path_join(FILE_NAME + ".bak")):
		return SaveDatabase.new().load_game(directory, registry)
	var path = directory.path_join(LEGACY_FILE_NAME)
	if not FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".bak"):
		var imported = LegacySaveImporter.import_game(directory, registry)
		if imported.error == OK:
			imported.merge({"token": {}, "source": "saven.ews", "recovered": false})
		return imported
	var result = _load_json(path, registry)
	if result.error != OK and recoverable(result.error) and FileAccess.file_exists(path + ".bak"):
		var backup = _load_json(path + ".bak", registry)
		if backup.error == OK:
			backup.merge({"token": {}, "source": path + ".bak", "recovered": true, "warning": "Recovered the previous JSON save; the original was preserved."})
			return backup
	if result.error == OK:
		result.merge({"token": {}, "source": path, "recovered": false})
	return result

static func _load_json(path: String, registry: ContentRegistry) -> Dictionary:
	var file = FileAccess.open(path, FileAccess.READ)
	if not file:
		return failure(FileAccess.get_open_error(), "Cannot open save: " + path)
	if file.get_length() > MAX_FILE_BYTES:
		return failure(ERR_FILE_CORRUPT, "Save exceeds the supported size")
	var parser = JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return failure(ERR_FILE_CORRUPT, "Malformed save JSON")
	return decode(parser.data, registry)

# Compatibility errors are never permission to roll back to an older world.
static func recoverable(error: Error) -> bool:
	return error in [ERR_FILE_CORRUPT, ERR_INVALID_DATA, ERR_FILE_NOT_FOUND]

static func begin_decode(document, registry: ContentRegistry = null) -> Dictionary:
	if not document is Dictionary or document.get("format") != FORMAT:
		return failure(ERR_FILE_UNRECOGNIZED, "Unrecognized save format")
	if not integer(document.get("version"), 1, VERSION):
		return failure(ERR_FILE_UNRECOGNIZED, "Unsupported save version")
	for key in document:
		if key not in ["format", "version", "world", "camera", "tick", "paused", "content_ids", "mods", "mod_state"]:
			return failure(ERR_FILE_CORRUPT, "Unknown save document field")
	if registry == null:
		registry = ContentRegistry.built_in()
	var mapping: Array[int] = []
	var saved_owners = {"core": true}
	if document.version == 1:
		for tile in range(TileCatalog.LEGACY_CORE_COUNT):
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
	if not data is Dictionary or not integer(data.get("size"), 0, WorldTypes.MAX_WORLD_SIZE) or not integer(data.get("seed"), 0, 2147483647):
		return failure(ERR_FILE_CORRUPT, "Invalid world metadata")
	for key in data:
		if key not in ["size", "seed", "generation", "chunks", "edits", "claims"]:
			return failure(ERR_FILE_CORRUPT, "Unknown world metadata field")
	var world = WorldData.new(int(data.size), int(data.seed), registry)
	var generation: Variant = data.get("generation", {})
	if generation is Dictionary and generation.has("streaming") and integer(generation.get("version"), 2, 9007199254740991) and int(generation.version) not in [14, 15, 16, 17, 18, 19]:
		return failure(ERR_UNAVAILABLE, "This procedural world requires a different terrain generator version")
	if generation is Dictionary and generation.get("streaming") is Dictionary and integer(generation.streaming.get("version"), 1, 9007199254740991) and int(generation.streaming.version) not in [1, 2]:
		return failure(ERR_UNAVAILABLE, "This procedural world requires a different terrain streaming version")
	if not TerrainGenerationProfile.valid_metadata(generation, world.map_size):
		return failure(ERR_FILE_CORRUPT, "Invalid generation metadata")
	if world.is_ocean() and (generation.is_empty() or not generation.has("streaming")):
		return failure(ERR_FILE_CORRUPT, "Ocean worlds require a generation descriptor")
	if generation.has("streaming") and generation.streaming.rules_hash != ProceduralTerrain.rules_hash(registry):
		return failure(ERR_UNAVAILABLE, "Generation rules changed since this procedural world was created")
	if not generation.is_empty():
		# JSON decodes integral fields as floats. Restore their canonical types so
		# in-memory snapshots compare identically before and after a save/load.
		world.generation_info = {"version": int(generation.version), "profile": TerrainGenerationProfile.from_dictionary(generation.profile).snapshot(), "start": [int(generation.start[0]), int(generation.start[1])]}
		if generation.has("geography"):
			world.generation_info.geography = OceanGeography.canonical(generation.geography)
		if generation.has("streaming"):
			world.generation_info.streaming = ProceduralTerrain.descriptor(registry, world.is_ocean())
	if world.is_ocean():
		if world.claims.restore(data.get("claims"), world.world_seed, world.generation_info.profile.ocean_density, world.generation_info.profile.get("ocean_island_scale", 1.0), world.generation_info.profile.get("ocean_cluster_layout", 0)) != OK:
			return failure(ERR_FILE_CORRUPT, "Invalid island claims")
	elif data.has("claims"):
		return failure(ERR_FILE_CORRUPT, "Finite worlds do not contain ocean claims")
	if data.has("edits"):
		if not world.is_procedural() or not data.edits is Array or data.edits.size() > ProceduralTerrain.MAX_EDITS:
			return failure(ERR_FILE_CORRUPT, "Invalid procedural terrain journal")
		var seen_edits = {}
		world.notifications_enabled = false
		for edit in data.edits:
			if not edit is Array or edit.size() != 4 or not world.valid_position(edit.slice(0, 2)) or not integer(edit[2], 0, 5) or not integer(edit[3], -1, mapping.size() - 1):
				return failure(ERR_FILE_CORRUPT, "Invalid terrain edit")
			var address = Vector3i(edit[0], edit[1], edit[2])
			if seen_edits.has(address) or edit[3] == -1 and edit[2] == 0:
				return failure(ERR_FILE_CORRUPT, "Duplicate or invalid terrain edit")
			var tile = mapping[int(edit[3])] if edit[3] >= 0 else -1
			if tile >= 0 and registry.layer_for(tile) != int(edit[2]):
				return failure(ERR_FILE_CORRUPT, "Invalid terrain edit layer")
			seen_edits[address] = true
			world.set_cell(address.x, address.y, address.z, tile)
		world.notifications_enabled = true
	elif world.is_procedural():
		return failure(ERR_FILE_CORRUPT, "Missing procedural terrain journal")
	var camera = document.get("camera", {})
	if not camera is Dictionary or (not camera.is_empty() and (camera.size() not in [2, 3] or not pair(camera.get("position"), -32768, 32768) or not pair(camera.get("zoom"), 0.25, 16))):
		return failure(ERR_FILE_CORRUPT, "Invalid camera state")
	for key in camera:
		if key not in ["position", "zoom", "origin"]:
			return failure(ERR_FILE_CORRUPT, "Unknown camera field")
	if camera.has("origin") and (not world.is_ocean() or not world.valid_position(camera.origin)):
		return failure(ERR_FILE_CORRUPT, "Invalid camera origin")
	if camera.has("origin"):
		camera = camera.duplicate(true)
		camera.origin = [int(camera.origin[0]), int(camera.origin[1])]
	if not integer(document.get("tick", 0), 0, 9007199254740991):
		return failure(ERR_FILE_CORRUPT, "Invalid simulation tick")
	if not document.get("paused", false) is bool:
		return failure(ERR_FILE_CORRUPT, "Invalid pause state")
	return {"error": OK, "world": world, "mapping": mapping, "saved_owners": saved_owners, "document": document, "camera": camera, "tick": int(document.get("tick", 0)), "paused": document.get("paused", false)}

static func decode(document, registry: ContentRegistry = null) -> Dictionary:
	var context = begin_decode(document, registry)
	if context.error != OK:
		return context
	var world: WorldData = context.world
	var mapping: Array[int] = context.mapping
	var records = document.world.get("chunks")
	var max_chunks = ceili(float(world.map_size) / WorldTypes.CHUNK_SIZE)
	if not records is Array or records.size() > max_chunks * max_chunks:
		return failure(ERR_FILE_CORRUPT, "Invalid chunk count")
	for record in records:
		if not record is Dictionary or not pair(record.get("coords"), 0, max_chunks - 1, true):
			return failure(ERR_FILE_CORRUPT, "Invalid chunk coordinate")
		var terrain = record.get("terrain")
		if not terrain is Array or terrain.size() != SaveChunkCodec.CELLS:
			return failure(ERR_FILE_CORRUPT, "Invalid terrain array")
		for tile in terrain:
			if not integer(tile, 0, mapping.size() - 1):
				return failure(ERR_FILE_CORRUPT, "Invalid terrain ID")
		var entries = record.get("objects")
		if not entries is Array or entries.size() > SaveChunkCodec.MAX_OBJECTS:
			return failure(ERR_FILE_CORRUPT, "Invalid object array")
		var objects: Dictionary[Vector3i, int] = {}
		for entry in entries:
			if not entry is Array or entry.size() != 4 or not integer(entry[0], 0, 31) or not integer(entry[1], 0, 31) or not integer(entry[2], 1, 5) or not integer(entry[3], 0, mapping.size() - 1):
				return failure(ERR_FILE_CORRUPT, "Invalid object record")
			var position = Vector3i(entry[0], entry[1], entry[2])
			if objects.has(position):
				return failure(ERR_FILE_CORRUPT, "Duplicate object")
			objects[position] = int(entry[3])
		var result = restore_chunk(world, Vector2i(record.coords[0], record.coords[1]), PackedInt32Array(terrain), objects, mapping)
		if result.error != OK:
			return result
	return finish_decode(context)

static func restore_chunk(world: WorldData, coords: Vector2i, terrain: PackedInt32Array, objects: Dictionary, mapping: Array[int]) -> Dictionary:
	if world.is_procedural():
		return failure(ERR_FILE_CORRUPT, "Procedural saves contain edits, not generated baseline chunks")
	var count = ceili(float(world.map_size) / WorldTypes.CHUNK_SIZE)
	if coords.x < 0 or coords.y < 0 or coords.x >= count or coords.y >= count or world.chunks.has(coords):
		return failure(ERR_FILE_CORRUPT, "Invalid/duplicate chunk coordinate")
	if terrain.size() != SaveChunkCodec.CELLS or objects.size() > SaveChunkCodec.MAX_OBJECTS:
		return failure(ERR_FILE_CORRUPT, "Invalid chunk size")
	var chunk = WorldChunkData.new()
	for i in range(terrain.size()):
		var tile = terrain[i]
		if tile < 0 or tile >= mapping.size() or world.content.layer_for(mapping[tile]) != 0:
			return failure(ERR_FILE_CORRUPT, "Invalid terrain ID")
		var position = coords * WorldTypes.CHUNK_SIZE + Vector2i(i % WorldTypes.CHUNK_SIZE, i / WorldTypes.CHUNK_SIZE)
		if not world.contains(position) and mapping[tile] != WorldTypes.Tile.WATER:
			return failure(ERR_FILE_CORRUPT, "Non-water terrain outside world bounds")
		chunk.terrain[i] = mapping[tile]
	for position in objects:
		var tile = objects[position]
		if not position is Vector3i or not tile is int or position.x < 0 or position.y < 0 or position.x >= 32 or position.y >= 32 or position.z < 1 or position.z > 5 or tile < 0 or tile >= mapping.size():
			return failure(ERR_FILE_CORRUPT, "Invalid object record")
		if world.content.layer_for(mapping[tile]) != position.z or not world.contains(coords * WorldTypes.CHUNK_SIZE + Vector2i(position.x, position.y)):
			return failure(ERR_FILE_CORRUPT, "Invalid object layer or position")
		chunk.objects[position] = mapping[tile]
	world.chunks[coords] = chunk
	return {"error": OK, "chunk": chunk}

static func finish_decode(context: Dictionary) -> Dictionary:
	var document: Dictionary = context.document
	var world: WorldData = context.world
	var saved_owners: Dictionary = context.saved_owners
	if document.version == VERSION:
		var state_error = world.mod_state.restore(document.get("mod_state"), world)
		if state_error != OK:
			return failure(state_error, "Invalid or incompatible mod state")
		for key in document.mod_state.systems:
			if not saved_owners.has(key.split(":")[0]):
				return failure(ERR_FILE_CORRUPT, "State owner missing from saved mod profile")
	return {"error": OK, "world": world, "camera": context.camera, "tick": context.tick, "paused": context.paused}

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
