class_name ModStateStore
extends RefCounted

signal changed(scope: String, key: String, value: Variant)
const MAX_RECORDS = 65536
const MAX_SNAPSHOT_BYTES = 16 * 1024 * 1024
var _data: Dictionary = {"systems": {}, "things": {}}
var _sizes: Dictionary = {}
var _bytes: int = 64

static func thing_key(position: Vector2i, layer: int) -> String:
	return "%d:%d:%d" % [position.x, position.y, layer]

func get_value(scope: String, key: String, fallback: Variant = null) -> Variant:
	return ModData.copy_value(_data[scope].get(key, fallback))

func set_value(scope: String, key: String, value: Variant) -> Error:
	if not _data.has(scope) or not ModData.bounded_value(value):
		return ERR_INVALID_DATA
	if value != null and not _data[scope].has(key) and _data[scope].size() >= MAX_RECORDS:
		return ERR_OUT_OF_MEMORY
	if _data[scope].get(key) == value:
		return OK
	var address = scope + "/" + key
	var size = record_size(key, value) if value != null else 0
	if _bytes - int(_sizes.get(address, 0)) + size > MAX_SNAPSHOT_BYTES:
		return ERR_OUT_OF_MEMORY
	_bytes += size - int(_sizes.get(address, 0))
	if value == null:
		_data[scope].erase(key)
		_sizes.erase(address)
	else:
		_data[scope][key] = ModData.copy_value(value)
		_sizes[address] = size
	changed.emit(scope, key, ModData.copy_value(value))
	return OK

func snapshot() -> Dictionary:
	return _data.duplicate(true)

func restore(value: Variant, world: WorldData) -> Error:
	if not value is Dictionary or value.size() != 2 or not value.get("systems") is Dictionary or not value.get("things") is Dictionary:
		return ERR_INVALID_DATA
	if value.systems.size() > MAX_RECORDS or value.things.size() > MAX_RECORDS:
		return ERR_OUT_OF_MEMORY
	var owners = {"core": true}
	for mod in world.content.profile():
		owners[mod.id] = true
	for scope in ["systems", "things"]:
		if value[scope].size() > MAX_RECORDS:
			return ERR_OUT_OF_MEMORY
		for key in value[scope]:
			if not key is String or not ModData.bounded_value(value[scope][key]):
				return ERR_INVALID_DATA
			if scope == "systems":
				if not ModData.content_id(key) or not owners.has(key.split(":")[0]):
					return ERR_DOES_NOT_EXIST
			else:
				var parts = key.split(":")
				if parts.size() != 3:
					return ERR_INVALID_DATA
				for part in parts:
					if not part.is_valid_int():
						return ERR_INVALID_DATA
				var position = Vector2i(int(parts[0]), int(parts[1]))
				var layer = int(parts[2])
				var record: Variant = value.things[key]
				if not world.contains(position) or layer < 0 or layer > 5 or key != thing_key(position, layer) or not record is Dictionary or record.size() != 2 or not record.get("state") is Dictionary:
					return ERR_INVALID_DATA
				var tile = world.get_cell(position.x, position.y, layer)
				if record.get("definition") != world.content.id_for(tile) or world.content.behavior_for(tile).is_empty():
					return ERR_INVALID_DATA
	var sizes = {}
	var bytes = 64
	for scope in ["systems", "things"]:
		for key in value[scope]:
			var size = record_size(key, value[scope][key])
			sizes[scope + "/" + key] = size
			bytes += size
			if bytes > MAX_SNAPSHOT_BYTES:
				return ERR_OUT_OF_MEMORY
	_data = value.duplicate(true)
	_sizes = sizes
	_bytes = bytes
	return OK

static func record_size(key: String, value: Variant) -> int:
	return 16 + key.to_utf8_buffer().size() + JSON.stringify(value).to_utf8_buffer().size()
