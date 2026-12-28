extends RefCounted

# Client-only chart thumbnails. Each canonical address has one slot across
# seeds, so travelling around the world or rolling new maps cannot grow this
# cache indefinitely. These bytes never supply terrain or save data.
const FIRST = 64
const LAST = 1024
const FORMAT = 1

static func span(bounds: Rect2i, step: int) -> Rect2i:
	var first = Vector2i(WorldTypes.floor_div(bounds.position.x,step),WorldTypes.floor_div(bounds.position.y,step))
	var last = Vector2i(WorldTypes.floor_div(bounds.end.x-1,step),WorldTypes.floor_div(bounds.end.y-1,step))
	return Rect2i(first,last-first+Vector2i.ONE)

static func _signature(key: String) -> PackedByteArray:
	return str([FORMAT,TerrainGenerationProfile.VERSION,key]).to_utf8_buffer()

static func _lengths(bounds: Rect2i) -> Dictionary:
	var sizes = {}
	var step = FIRST
	while step <= LAST:
		sizes[step] = span(bounds,step).get_area()*4
		step *= 2
	return sizes

static func read(path: String, key: String, bounds: Rect2i) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path): return {}
	var file = FileAccess.open(path,FileAccess.READ)
	var header = _signature(key)
	if not file or file.get_length() <= header.size()+4 or file.get_length() > 256*1024: return {}
	if file.get_buffer(header.size()) != header: return {}
	var checksum = file.get_32()
	var packed = file.get_buffer(file.get_length()-file.get_position())
	if hash(packed) != checksum: return {}
	var sizes = _lengths(bounds)
	var total = 0
	for length in sizes.values(): total += length
	var bytes = packed.decompress(total,FileAccess.COMPRESSION_ZSTD)
	if bytes.size() != total: return {}
	var levels = {}
	var start = 0
	for step in sizes:
		levels[step] = bytes.slice(start,start+sizes[step])
		start += sizes[step]
	return levels

static func write(path: String, key: String, levels: Dictionary) -> void:
	if path.is_empty(): return
	var bytes = PackedByteArray()
	var step = FIRST
	while step <= LAST:
		bytes.append_array(levels[step])
		step *= 2
	var packed = bytes.compress(FileAccess.COMPRESSION_ZSTD)
	if packed.is_empty(): return
	var tmp = path + ".tmp"
	var file = FileAccess.open(tmp,FileAccess.WRITE)
	if not file: return
	file.store_buffer(_signature(key))
	file.store_32(hash(packed))
	file.store_buffer(packed)
	file.close()
	if DirAccess.rename_absolute(tmp,path) != OK:
		DirAccess.remove_absolute(tmp)
