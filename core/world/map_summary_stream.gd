class_name MapSummaryStream
extends Node

const REFRESH_MSEC = 2000
const PAGE_DELAY_MSEC = 60
var world: WorldData
var network: ClientNetwork
var last_error: Error = OK
var _wanted: Rect2i
var _area: Rect2i
var _pending = ""
var _sequence = 0
var _sent_at = 0
var _next_at = 0
var _token = ""
var _cursor: Array = []
var _records = PackedInt32Array()
var _windows: Array[Dictionary] = []
var _window_index = 0
var _tokens = PackedStringArray()

func bind_world(value: WorldData, connection: ClientNetwork) -> void:
	world = value
	network = connection
	world.pages.network = network
	world.pages.seed_value = world.world_seed
	_wanted = Rect2i()
	_restart()

func request_view(cells: Rect2i) -> void:
	if not cells.has_area(): return
	# Quiet panning reuses a padded spatial window, not a request per pixel.
	if _wanted.encloses(cells): return
	var block = 128
	var first = Vector2i(WorldTypes.floor_div(cells.position.x,block),WorldTypes.floor_div(cells.position.y,block))*block-Vector2i.ONE*block
	var last = Vector2i(ceili(float(cells.end.x)/block),ceili(float(cells.end.y)/block))*block+Vector2i.ONE*block
	_wanted = Rect2i(first,last-first)
	_restart()

func invalidate() -> void:
	_next_at = 0

func _restart() -> void:
	_pending = ""
	_token = ""
	_cursor.clear()
	_records = PackedInt32Array()
	_windows.assign(WorldGeography.wrapped_windows(_wanted) if world and world.is_ocean() else [{"bounds":_wanted,"offset":Vector2i.ZERO}])
	_window_index = 0
	_tokens.clear()
	_area = _windows[0].bounds if not _windows.is_empty() else Rect2i()
	_next_at = 0

func _process(_delta: float) -> void:
	if not world or not network or not network.ready_for_commands or not _wanted.has_area() or not _area.has_area(): return
	var now = Time.get_ticks_msec()
	if not _pending.is_empty():
		if now-_sent_at > 45000:
			_restart()
			last_error = ERR_TIMEOUT
			_next_at = now+1000
		return
	if now < _next_at: return
	if _wanted.size.x > GameProtocol.MAP_SPAN or _wanted.size.y > GameProtocol.MAP_SPAN:
		last_error = ERR_PARAMETER_RANGE_ERROR
		_next_at = now+REFRESH_MSEC
		return
	_sequence += 1
	var id = "map:%d" % _sequence
	var message = {"type":"map_summary","id":id,"bounds":[_area.position.x,_area.position.y,_area.size.x,_area.size.y]}
	if not _cursor.is_empty():
		message.cursor = _cursor
		message.revision = _token
	elif _windows.size() == 1 and _wanted == _area and world.map_summary.bounds == _area: message.known_revision = world.map_summary.token
	if network.send(message):
		_pending = id
		_sent_at = now

func receive(message: Dictionary) -> bool:
	if world and world.pages.receive(message): return true
	if message.get("type") == "event":
		invalidate()
		return false
	if message.get("type") != "result" or not str(message.get("id","")).begins_with("map:"): return false
	if message.get("id") != _pending: return true
	_pending = ""
	var now = Time.get_ticks_msec()
	if not message.get("ok",false):
		_restart()
		last_error = ERR_BUSY
		_next_at = now+1000
		return true
	var page: Variant = message.get("value")
	if not page is Dictionary or not page.get("revision") is String or not page.get("records") is Array or page.records.size() > GameProtocol.MAP_PAGE or page.get("bounds") != [_area.position.x,_area.position.y,_area.size.x,_area.size.y]:
		_invalid_page()
		return true
	if not _token.is_empty() and page.revision != _token:
		_invalid_page()
		return true
	if page.get("not_modified",false):
		_cursor.clear()
		_next_at = now+REFRESH_MSEC
		last_error = OK
		return true
	_token = page.revision
	for entry in page.records:
		if not entry is Array or entry.size() != 4 or not DataChecks.pair(entry.slice(0,2),-GameProtocol.COORDINATE,GameProtocol.COORDINATE,true) or not _area.has_point(Vector2i(entry[0],entry[1])) or not DataChecks.integer(entry[2],1,WorldTypes.LAYER_COUNT-1) or not DataChecks.integer(entry[3],-1,world.content.count()-1) or entry[3] != -1 and world.content.layer_for(int(entry[3])) != int(entry[2]):
			_invalid_page()
			return true
		var offset: Vector2i = _windows[_window_index].offset
		_records.append_array(PackedInt32Array([int(entry[0])+offset.x,int(entry[1])+offset.y,int(entry[2]),int(entry[3])]))
	if _records.size() > GameProtocol.MAP_RECORDS*4:
		_invalid_page()
		return true
	if page.get("complete") == true:
		_tokens.append(_token)
		_cursor.clear()
		_token = ""
		_window_index += 1
		if _window_index < _windows.size():
			_area = _windows[_window_index].bounds
			_next_at = now+PAGE_DELAY_MSEC
		else:
			if world.map_summary.install(_wanted,_records,"|".join(_tokens)): world.revision += 1
			_restart()
			_next_at = now+REFRESH_MSEC
		last_error = OK
	elif page.get("next_cursor") is Array and page.next_cursor.size() == 4 and not page.records.is_empty() and page.next_cursor != _cursor:
		_cursor = page.next_cursor
		_next_at = now+PAGE_DELAY_MSEC
	else: _invalid_page()
	return true

func _invalid_page() -> void:
	_restart()
	last_error = ERR_INVALID_DATA
	_next_at = Time.get_ticks_msec()+REFRESH_MSEC

func has_coverage(cells: Rect2i) -> bool:
	return world != null and not world.map_summary.token.is_empty() and world.map_summary.bounds.encloses(cells)
