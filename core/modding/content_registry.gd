class_name ContentRegistry
extends RefCounted

# A session owns one frozen registry. Worker snapshots share its read-only values.
# Numeric IDs are compact runtime handles; only namespaced IDs are persistent.
const MAX_DEFINITIONS = 4096
var _definitions: Array[Dictionary] = []
var _ids: Dictionary = {}
var _pending: Dictionary = {}
var _assets: Dictionary = {}
var _profile: Array = []
var _frozen: bool = false
var _fingerprint: String = ""

func _init() -> void:
	for tile in range(TileCatalog.DEFINITIONS.size()):
		var old: Array = TileCatalog.DEFINITIONS[tile]
		var id = "core:" + String(old[0]).to_lower()
		_ids[id] = tile
		var ground = old[1] == WorldTypes.Layer.TERRAIN and tile != WorldTypes.Tile.WATER
		_definitions.append({"id": id, "name": old[0], "layer": old[1], "source": old[2], "visual": {"base": id}, "behavior": "", "walkable": ground or tile == WorldTypes.Tile.BRIDGE, "supports_objects": ground, "blocks_movement": old[1] in [WorldTypes.Layer.FENCE, WorldTypes.Layer.WALL],
			"supports_bridges": tile == WorldTypes.Tile.WATER, "spans_water": tile == WorldTypes.Tile.BRIDGE})

static func built_in() -> ContentRegistry:
	var registry = ContentRegistry.new()
	registry.freeze([], {})
	return registry

func register_tile(owner: String, value: Variant) -> Error:
	if _frozen:
		return ERR_LOCKED
	if not value is Dictionary or not ModData.json_value(value) or not ModData.content_id(value.get("id")):
		return ERR_INVALID_DATA
	var id: String = value.id
	if not id.begins_with(owner + ":") or owner == "core":
		return ERR_UNAUTHORIZED
	if _ids.has(id) or _pending.has(id):
		return ERR_ALREADY_EXISTS
	if _definitions.size() + _pending.size() >= MAX_DEFINITIONS or not SaveService.integer(value.get("layer"), 0, 5):
		return ERR_INVALID_DATA
	for key in value:
		if not key in ["id", "name", "layer", "visual", "behavior", "walkable", "supports_objects", "blocks_movement", "supports_bridges", "spans_water", "rendering"]:
			return ERR_INVALID_DATA
	if value.has("rendering") and not _valid_rendering(value.rendering, int(value.layer)):
		return ERR_INVALID_DATA
	for key in ["walkable", "supports_objects", "blocks_movement", "supports_bridges", "spans_water"]:
		if value.has(key) and not value[key] is bool:
			return ERR_INVALID_DATA
	if (value.get("supports_bridges", false) and value.layer != 0) or (value.get("spans_water", false) and value.layer != WorldTypes.Layer.PATH):
		return ERR_INVALID_DATA
	var visual = value.get("visual")
	if not visual is Dictionary or visual.size() != 1 and visual.size() != 2:
		return ERR_INVALID_DATA
	if visual.has("base"):
		if visual.size() != 1 or not ModData.content_id(visual.base):
			return ERR_INVALID_DATA
	elif not ModData.relative_path(visual.get("texture")) or not visual.get("region") is Array or visual.region.size() != 4:
		return ERR_INVALID_DATA
	else:
		for coordinate in visual.region:
			if not SaveService.integer(coordinate, 0, 1024):
				return ERR_INVALID_DATA
		if visual.region[2] < 1 or visual.region[3] < 1 or visual.region[2] > 64 or visual.region[3] > 64:
			return ERR_INVALID_DATA
		if value.layer < 5 and (visual.region[2] != 8 or visual.region[3] != 8):
			return ERR_INVALID_DATA
		visual = visual.duplicate(true)
		visual.texture = owner + "/" + visual.texture
	var behavior = value.get("behavior", "")
	if not behavior is String or (not behavior.is_empty() and not ModData.content_id(behavior)):
		return ERR_INVALID_DATA
	if value.layer == 0 and not behavior.is_empty():
		return ERR_UNAVAILABLE
	if not value.get("name", id) is String:
		return ERR_INVALID_DATA
	_pending[id] = {"id": id, "name": value.get("name", id), "layer": int(value.layer), "source": -1, "visual": visual, "behavior": behavior, "walkable": value.get("walkable", value.layer == 0), "supports_objects": value.get("supports_objects", value.layer == 0), "blocks_movement": value.get("blocks_movement", value.layer == 4),
		"supports_bridges": value.get("supports_bridges", false), "spans_water": value.get("spans_water", false)}
	if value.has("rendering"):
		_pending[id].rendering = value.rendering.duplicate(true)
	return OK

static func _valid_rendering(value: Variant, layer: int) -> bool:
	if not value is Dictionary:
		return false
	for key in value:
		if key not in ["grass_density", "shadow_height", "shadow_shape"]:
			return false
		if key == "shadow_shape":
			if value[key] not in ["none", "box", "canopy", "bush", "footprint", "sprite"] or layer not in [3, 4, 5]:
				return false
		else:
			if not (value[key] is float or value[key] is int) or not is_finite(float(value[key])):
				return false
			if key == "grass_density" and (layer != 0 or value[key] < 0 or value[key] > 1):
				return false
			if key == "shadow_height" and (layer not in [3, 4, 5] or value[key] < 0 or value[key] > 24):
				return false
	return true

func add_asset(id: String, bytes: PackedByteArray) -> void:
	assert(not _frozen)
	_assets[id] = bytes

func patch_tile(owner: String, target: String, changes: Variant) -> Error:
	if _frozen:
		return ERR_LOCKED
	if not changes is Dictionary or changes.is_empty() or not ModData.content_id(target):
		return ERR_INVALID_DATA
	for key in changes:
		if key not in ["name", "visual", "behavior", "walkable", "supports_objects", "blocks_movement", "supports_bridges", "spans_water", "rendering"]:
			return ERR_UNAUTHORIZED
	var original: Dictionary = _pending.get(target, {}) if not _ids.has(target) else _definitions[_ids[target]]
	if original.is_empty():
		return ERR_DOES_NOT_EXIST
	# Reuse the definition validator; identity and layer are never patchable.
	var candidate = original.duplicate(true)
	candidate.erase("source")
	var probe_id = owner + ":patch_validation"
	candidate.id = probe_id
	if candidate.visual.has("texture"):
		# Existing texture references are already qualified by their original owner.
		candidate.visual = {"base": target} # Replaced below after validation.
	for key in changes:
		candidate[key] = changes[key]
	var probe = ContentRegistry.new()
	var error = probe.register_tile(owner, candidate)
	if error != OK:
		return error
	var patched: Dictionary = probe._pending[probe_id]
	patched.id = target
	if not changes.has("visual"):
		patched.visual = original.visual.duplicate(true)
		patched.source = original.source
	if _ids.has(target):
		_definitions[_ids[target]] = patched
	else:
		_pending[target] = patched
	return OK

func freeze(profile: Array, behaviors: Dictionary) -> Error:
	if _frozen:
		return ERR_LOCKED
	var keys = _pending.keys()
	keys.sort()
	for id in keys:
		_ids[id] = _definitions.size()
		_definitions.append(_pending[id])
	for definition in _definitions:
		if not definition.behavior.is_empty() and not behaviors.has(definition.behavior):
			return ERR_DOES_NOT_EXIST
		if definition.source >= 0:
			continue
		var visual: Dictionary = definition.visual
		if visual.has("base"):
			# Base visuals deliberately refer to core art: no recursive inheritance.
			var base = resolve(visual.base)
			if base < 0 or base >= TileCatalog.DEFINITIONS.size() or layer_for(base) != definition.layer:
				return ERR_INVALID_DATA
		elif not _assets.has(visual.texture):
			return ERR_FILE_NOT_FOUND
	_profile = profile.duplicate(true)
	_pending.clear()
	_frozen = true
	_fingerprint = ModData.digest({"api": ModData.API_VERSION, "content_schema": ModData.CONTENT_VERSION, "definitions": _definitions, "mods": _profile})
	return OK

func resolve(id: String) -> int:
	return _ids.get(id, -1)

func is_valid(tile: int) -> bool:
	return tile >= 0 and tile < _definitions.size()

func layer_for(tile: int) -> int:
	return int(_definitions[tile].layer) if is_valid(tile) else -1

func id_for(tile: int) -> String:
	return _definitions[tile].id if is_valid(tile) else ""

func name_for(tile: int) -> String:
	return _definitions[tile].name if is_valid(tile) else "UNKNOWN"

func flag(tile: int, key: String) -> bool:
	return bool(_definitions[tile].get(key, false)) if is_valid(tile) else false

func behavior_for(tile: int) -> String:
	return _definitions[tile].behavior if is_valid(tile) else ""

func definition(tile: int) -> Dictionary:
	return _definitions[tile].duplicate(true) if is_valid(tile) else {}

func count() -> int:
	return _definitions.size()

func id_table() -> Array:
	var table = []
	for definition_value in _definitions:
		table.append(definition_value.id)
	return table

func profile() -> Array:
	return _profile.duplicate(true)

func fingerprint() -> String:
	return _fingerprint

func asset_bytes(id: String) -> PackedByteArray:
	return _assets.get(id, PackedByteArray())

func asset_ids() -> Array:
	var keys = _assets.keys()
	keys.sort()
	return keys
