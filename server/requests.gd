class_name NativeRequests
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var s: Node:
	get: return _server.get_ref()
var callbacks: Dictionary = {}
var next_id = 0
var _closed = false

func _init(server: Node):
	_server = weakref(server)

func id() -> String:
	next_id += 1
	return s.boot + ":" + str(next_id)

func db(request: Dictionary, callback: Callable):
	if _closed:
		callback.call(GameProtocol.failure("unavailable", "Server stopped"))
		return
	var id = id()
	request.request_id = id
	request.world = s.config.get("world", "ocean")
	callbacks[id] = {"callback": callback, "deadline": Time.get_ticks_msec() + 45000}
	if not s.kernel.submit(JSON.stringify(DataChecks.native_value(request))):
		callbacks.erase(id)
		callback.call(GameProtocol.failure("busy", "Server is busy; retry"))

func complete(id: String, result: Dictionary):
	if callbacks.has(id):
		var callback: Callable = callbacks[id].callback
		callbacks.erase(id)
		callback.call(result)

func expire():
	var now = Time.get_ticks_msec()
	for id in callbacks.keys():
		if callbacks[id].deadline < now:
			complete(id, GameProtocol.failure("timeout", "Server request timed out; retry"))

func shutdown():
	_closed = true
	var pending = callbacks.values()
	callbacks.clear()
	for entry in pending:
		entry.callback.call(GameProtocol.failure("unavailable", "Server stopped"))
