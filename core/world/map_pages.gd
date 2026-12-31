class_name MapPages
extends RefCounted

# One connection and world per cache. Keys use canonical page coordinates.
# A view owns references to the pages it needs until its worker finishes.
# Requests have no simulation interest or server-side subscription lifetime.
const LIMIT = 48 * 1024 * 1024
const MAX_ENTRIES = 1024
const MAX_PENDING = 5
# A cold global survey runs alongside the camera. Reserve two slots for
# what the player is looking at, even with a link at the send limit.
const SURVEY_PENDING = MAX_PENDING - 2
const BASIN = 0
const SITES = -1
const EXHIBIT = -2
const ISLANDS = -3
const NAMES = -4
const TOWNS = -5
# Only the basin, regional names and 256 m coast survey go to disk.
# Match ew_terrain::SURVEY_VERSION across changes to local settlements.
const SURVEY_VERSION = 59
const NAME_BYTES = 36
const SITE_BYTES = 24
var network: ClientNetwork
var archive_dir = ""
var seed_value: int
var geography_id = ""
# Row-major coast dependencies followed by basin and names. A connection
# owns one immutable set, also used by the background chart reader.
const SURVEY_GRID = Vector2i(48, 12)
var _survey_keys := PackedStringArray()
var received_bytes = 0
var request_count = 0
var hits = 0
var _cache = {}
var _bytes = 0
var _pending = {}
var _waiting = {}
var map_only = false
var _credits = 5.0
var _last = 0
var _pause_until = 0
var packaged_pages = 0

static func side(step: int) -> int:
	return 64 if step == 1024 else 128

static func span(step: int) -> int:
	if step == ISLANDS: return 8192
	if step == TOWNS: return 4096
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
	if step == BASIN or step == NAMES: return Vector3i(0,0,step)
	var n = span(step)
	return Vector3i(WorldGeography.wrap_x(coords.x*n)/n,coords.y,step)

static func _valid_size(step: int, count: int) -> bool:
	match step:
		BASIN: return count == (WorldGeography.CIRCUMFERENCE/1024)*(WorldGeography.HALF_HEIGHT/512)
		NAMES: return count > 0 and count <= NAME_BYTES*4096 and count%NAME_BYTES == 0
		EXHIBIT: return count >= 16*ChunkCodec.RAW+72 and count <= 16*ChunkCodec.MAX_RAW+72
		ISLANDS: return count >= 0 and count <= 600000 and count%20 == 0
		TOWNS, SITES: return count >= 0 and count <= 600000 and count%SITE_BYTES == 0
		1: return count == 128*128*12
		4,8: return count == 128*128*8
		256:
			# At most one 16 x 16 elevation survey per coarse sounding.
			var extra = count - 128*128*6
			return extra >= 0 and extra % 258 == 0 and extra / 258 <= 128*128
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
	if archive_dir.is_empty() or address.z not in [BASIN, NAMES, 256]: return ""
	return archive_dir.path_join("map_%d_%d_%d.chart" % [address.z,address.x,address.y])

func set_survey_keys(keys: Variant) -> bool:
	if not keys is Array or keys.size() != SURVEY_GRID.x * SURVEY_GRID.y + 2: return false
	for key in keys:
		if not key is String or key.length() != 64 or not key.is_valid_hex_number(false): return false
	_survey_keys = PackedStringArray(keys)
	return true

func _signature(address: Vector3i, legacy := false) -> String:
	var source = geography_id
	if not legacy and not _survey_keys.is_empty():
		if address.z == BASIN: source = _survey_keys[-2]
		elif address.z == NAMES: source = _survey_keys[-1]
		elif address.z == 256:
			var p = Vector2i(address.x,address.y) + SURVEY_GRID / 2
			if Rect2i(Vector2i.ZERO,SURVEY_GRID).has_point(p):
				source = _survey_keys[p.y * SURVEY_GRID.x + p.x]
	return "%d:%d:%d:%s:%d:%d:%d" % [GameProtocol.VERSION,SURVEY_VERSION,
		seed_value,source,address.z,address.x,address.y]

# A survey worker reads through a private cache. It has no socket or
# mutable state in common with the camera's LRU and its pending requests.
func archive_reader() -> MapPages:
	if archive_dir.is_empty(): return null
	var reader := MapPages.new()
	reader.archive_dir = archive_dir
	reader.seed_value = seed_value
	reader.geography_id = geography_id
	reader._survey_keys = _survey_keys
	return reader

func archived(address: Vector3i) -> Variant:
	if _cache.has(address): return _cache[address]
	var path = _path(address)
	if path.is_empty(): return null
	if _read(address,path): return _cache[address]
	if OS.has_feature("local_play") and _read(address,"res://charts/" + path.get_file()):
		packaged_pages += 1
		return _cache[address]
	return null

func _read(address: Vector3i, path: String) -> bool:
	var file = FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length() > 900000: return false
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK: return false
	var record = json.data
	if not record is Dictionary: return false
	# Earlier archives remain usable only for the exact original reservation set.
	if record.get("source") != _signature(address) and record.get("source") != _signature(address,true): return false
	return _install(address,record)

func _install(address: Vector3i, record: Variant) -> bool:
	if not record is Dictionary or not DataChecks.integer(record.get("size"),0,128*128*264 if address.z == 256 else 600000): return false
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
func fetch(address: Vector3i, speculative: bool = false, survey: bool = false) -> Variant:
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
	if not network or not network.ready_for_commands or now < _pause_until: return null
	if _pending.size() >= (1 if speculative else (SURVEY_PENDING if survey else MAX_PENDING)): return null
	# Borrow the unused terrain-stream allowance only for visible island
	# pages. Keep speculative requests and the global survey at normal pace.
	var rate = 0.096 if map_only and address.z == 1 and not speculative else 0.036
	_credits = minf(MAX_PENDING, _credits + (now-_last)*rate)
	_last = now
	if _credits < (2.0 if survey else 1.0): return null
	request_count += 1
	var id = "page:%d" % request_count
	if network.send({"type":"map_page","id":id,"coords":[address.x,address.y],"step":address.z}):
		_pending[id] = {"sent":now,"key":address}
		_waiting[address] = true
		_credits -= 1.0
	return null

func collect(area: Rect2i, step: int, output: Dictionary, survey: bool = false) -> bool:
	var window = footprint(area,step)
	for y in range(window.position.y,window.end.y):
		for x in range(window.position.x,window.end.x):
			var pos = Vector2i(x,y)
			if output.has(pos): continue
			var address = key(pos,step)
			var data = fetch(address,false,survey)
			if data != null:
				output[pos] = data
			elif not _waiting.has(address) or _waiting.size() >= (SURVEY_PENDING if survey else MAX_PENDING):
				return false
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
	# Sweep the leading edge, not just its midpoint (usually already
	# resident). Limit speculation to one page and prioritise the long drag.
	var strip = cells
	var axis = 0 if absi(motion.x) >= absi(motion.y) else 1
	var reach = span(step)
	strip.position[axis] += cells.size[axis] if motion[axis] > 0 else -reach
	strip.size[axis] = reach
	prefetch(strip,step)

func stats() -> Dictionary:
	return {"resident":_bytes,"entries":_cache.size(),"pending":_pending.size(),"requests":request_count,"wire_bytes":received_bytes,"hits":hits}
