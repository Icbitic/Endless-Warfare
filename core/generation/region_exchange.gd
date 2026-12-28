extends RefCounted

# The local gateway discovers a region before the first chunk can be routed.
# A host in the same launch can reuse that immutable result on its own worker.
# The launcher owns this private directory. Only the gateway publishes.
const SLOTS = 16
const MAX_BYTES = 16 * 1024 * 1024
var _directory: String
var _writer: bool

func _init(directory: String, writer: bool) -> void:
	_directory = directory
	_writer = writer

func _path(key: String) -> String:
	return _directory.path_join("%02d.region" % (key.hash() % SLOTS))

func publish(key: String, region: Dictionary) -> void:
	if not _writer or region.is_empty(): return
	var target = _path(key)
	# Two discovery workers may publish different keys to the same slot.
	var staging = "%s.%d.tmp" % [target, OS.get_thread_caller_id()]
	var data = var_to_bytes([key, region])
	if data.size() > MAX_BYTES: return
	var file = FileAccess.open(staging, FileAccess.WRITE)
	if not file: return
	file.store_32(hash(data))
	file.store_buffer(data)
	file.flush()
	var valid = file.get_error() == OK
	file.close()
	if not valid or DirAccess.rename_absolute(staging, target) != OK:
		DirAccess.remove_absolute(staging)

func read(key: String) -> Dictionary:
	if _writer: return {}
	var file = FileAccess.open(_path(key), FileAccess.READ)
	if not file: return {}
	var size = file.get_length() - 4
	if size <= 0 or size > MAX_BYTES: return {}
	var checksum = file.get_32()
	var data = file.get_buffer(size)
	if data.size() != size or hash(data) != checksum: return {}
	# Do not deserialize objects. Collisions and damaged files are cache misses.
	var entry = bytes_to_var(data)
	if entry is Array and entry.size() == 2 and entry[0] == key and entry[1] is Dictionary:
		return entry[1]
	return {}
