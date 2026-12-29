class_name MapPages
extends RefCounted

# One connection and world per cache. Keys use canonical page coordinates.
# A view owns references to the pages it needs until its worker finishes.
# Requests have no simulation interest or server-side subscription lifetime.
const LIMIT = 48 * 1024 * 1024
const MAX_ENTRIES = 1024
const MAX_PENDING = 5
const BASIN = 0
const SITES = -1
const EXHIBIT = -2
const ISLANDS = -3
var network: ClientNetwork
var archive_dir = ""
var seed_value: int
var received_bytes = 0
var request_count = 0
var hits = 0
var _cache = {}
var _bytes = 0
var _pending = {}
var _waiting = {}
var _credits = 5.0
var _last = 0
var _pause_until = 0
var _disk_frame = -1
var _disk_reads = 0

static func side(step: int) -> int:
	return 64 if step == 1024 else 128

static func span(step: int) -> int:
	if step == ISLANDS: return 8192
	return 2048 if step == SITES else side(step)*step

static func footprint(area: Rect2i, step: int) -> Rect2i:
	var n = span(step)
	var first = Vector2i(WorldTypes.floor_div(area.position.x,n),WorldTypes.floor_div(area.position.y,n))
	var last = Vector2i(WorldTypes.floor_div(area.end.x-1,n),WorldTypes.floor_div(area.end.y-1,n))
	var pole = ceili(float(WorldGeography.HALF_HEIGHT)/n)
	first.y = maxi(first.y,-pole)
	last.y = mini(last.y,pole-1)
	return Rect2i(first,(last-first+Vector2i.ONE).max(Vector2i.ZERO))

static func key(coords: Vector2i, step: int) -> Vector3i:
	if step == BASIN: return Vector3i.ZERO
	var n = span(step)
	return Vector3i(WorldGeography.wrap_x(coords.x*n)/n,coords.y,step)

static func _valid_size(step: int, count: int) -> bool:
	match step:
		BASIN: return count == 768*192*4
		EXHIBIT: return count >= 16*ChunkCodec.RAW+72 and count <= 16*ChunkCodec.MAX_RAW+72
		ISLANDS: return count >= 0 and count <= 600000 and count%20 == 0
		SITES: return count >= 0 and count <= 600000 and count%16 == 0
		1: return count == 128*128*12
		4,8: return count == 128*128*8
		_: return count == side(step)*side(step)*6

func _store(address: Vector3i, data: PackedByteArray) -> void:
	if _cache.has(address): return
	while _bytes+data.size() > LIMIT or _cache.size() >= MAX_ENTRIES:
		var oldest = _cache.keys()[0]
		_bytes -= _cache[oldest].size()
		_cache.erase(oldest)
	_cache[address] = data
	_bytes += data.size()

func _path(address: Vector3i) -> String:
	if archive_dir.is_empty() or (address.z != BASIN and address.z < 256): return ""
	return archive_dir.path_join("map_%d_%d_%d.chart" % [address.z,address.x,address.y])

func _signature(address: Vector3i) -> String:
	return str([GameProtocol.VERSION,TerrainGenerationProfile.VERSION,seed_value,address])

func _read(address: Vector3i, path: String) -> bool:
	var file = FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length() > 900000: return false
	var record = JSON.parse_string(file.get_as_text())
	if not record is Dictionary or record.get("source") != _signature(address): return false
	return _install(address,record)

func _install(address: Vector3i, record: Variant) -> bool:
	if not record is Dictionary or not DataChecks.integer(record.get("size"),0,600000): return false
	var count = int(record.size)
	if not _valid_size(address.z,count) or not record.get("data") is String or record.data.length() > 810000: return false
	var packed = Marshalls.base64_to_raw(record.data)
	var data = packed.decompress(count,FileAccess.COMPRESSION_ZSTD) if count else PackedByteArray()
	if data.size() != count or ChunkCodec._hash(data) != record.get("hash"): return false
	_store(address,data)
	return true

func receive(message: Dictionary) -> bool:
	var id = str(message.get("id",""))
	if not _pending.has(id): return false
	var address: Vector3i = _pending[id].key
	_pending.erase(id)
	_waiting.erase(address)
	var value = message.get("value")
	if not message.get("ok",false) or not _install(address,value):
		_pause_until = Time.get_ticks_msec()+300
		return true
	received_bytes += value.data.length()
	var path = _path(address)
	if not path.is_empty():
		var file = FileAccess.open(path,FileAccess.WRITE)
		if file:
			value.source = _signature(address)
			file.store_string(JSON.stringify(value))
	return true

# Called on the main thread. A missing page schedules work and yields to the
# next frame. No waiting on a socket from a render worker or a camera callback.
func fetch(address: Vector3i, speculative: bool = false) -> Variant:
	if _cache.has(address):
		var hit = _cache[address]
		_cache.erase(address)
		_cache[address] = hit
		hits += 1
		return hit
	var now = Time.get_ticks_msec()
	for id in _pending.keys():
		if now-_pending[id].sent > 30000:
			_waiting.erase(_pending[id].key)
			_pending.erase(id)
	if _waiting.has(address): return null
	var path = _path(address)
	if not path.is_empty() and FileAccess.file_exists(path):
		if _disk_frame != Engine.get_process_frames():
			_disk_frame = Engine.get_process_frames()
			_disk_reads = 0
		if _disk_reads >= 3: return null
		_disk_reads += 1
		if _read(address,path): return _cache[address]
	if not network or not network.ready_for_commands or now < _pause_until: return null
	if _pending.size() >= (1 if speculative else MAX_PENDING): return null
	_credits = minf(MAX_PENDING, _credits + (now-_last)*0.036)
	_last = now
	if _credits < 1.0: return null
	request_count += 1
	var id = "page:%d" % request_count
	if network.send({"type":"map_page","id":id,"coords":[address.x,address.y],"step":address.z}):
		_pending[id] = {"sent":now,"key":address}
		_waiting[address] = true
		_credits -= 1.0
	return null

func collect(area: Rect2i, step: int, output: Dictionary) -> bool:
	var window = footprint(area,step)
	for y in range(window.position.y,window.end.y):
		for x in range(window.position.x,window.end.x):
			var pos = Vector2i(x,y)
			if output.has(pos): continue
			var data = fetch(key(pos,step))
			if data != null: output[pos] = data
			elif _waiting.size() >= MAX_PENDING or _disk_reads >= 3 and _disk_frame == Engine.get_process_frames(): return false
	return output.size() == window.get_area()

func prefetch(area: Rect2i, step: int) -> void:
	if not network or not _pending.is_empty(): return
	var window = footprint(area,step)
	for y in range(window.position.y,window.end.y):
		for x in range(window.position.x,window.end.x):
			var address = key(Vector2i(x,y),step)
			if not _cache.has(address):
				fetch(address,true)
				return

func predict(cells: Rect2i, motion: Vector2i, step: int) -> void:
	if motion == Vector2i.ZERO or step >= 256 or not _pending.is_empty(): return
	var edge = cells.get_center()+motion.sign()*cells.size/2
	var ahead = edge+motion.sign()*span(step)/2
	var window = footprint(Rect2i(ahead,Vector2i.ONE),step)
	if window.has_area(): fetch(key(window.position,step),true)

func stats() -> Dictionary:
	return {"resident":_bytes,"entries":_cache.size(),"pending":_pending.size(),"requests":request_count,"wire_bytes":received_bytes,"hits":hits}
