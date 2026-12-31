extends SceneTree

class Network extends ClientNetwork:
	var sent: Array[Dictionary] = []
	func send(message: Dictionary) -> bool:
		sent.append(message.duplicate(true))
		return true

func _initialize() -> void:
	var world = WorldData.new(0,12345)
	var network = Network.new()
	network.ready_for_commands = true
	var stream = MapSummaryStream.new()
	stream.bind_world(world,network)
	stream.request_view(Rect2i(-20,-20,40,40))
	stream._process(0.0)
	var first: Dictionary = network.sent[-1]
	var bounds: Array = first.bounds
	assert(stream.receive({"type":"result","id":first.id,"ok":true,"value":{
		"bounds":bounds,"revision":"stable","records":[[-1,-1,5,-1]],"complete":false,
		"next_cursor":[-1,-1,"-1:-1:5","island:a"]}}))
	assert(world.map_summary.records.is_empty(),"Partial pages cannot replace the visible snapshot")
	stream._next_at = 0
	stream._process(0.0)
	var second: Dictionary = network.sent[-1]
	assert(second.cursor.size() == 4 and second.revision == "stable")
	stream.receive({"type":"result","id":first.id,"ok":false})
	assert(stream._pending == second.id,"Late responses cannot cancel a new map page")
	stream.receive({"type":"result","id":second.id,"ok":true,"value":{
		"bounds":bounds,"revision":"stable","records":[[0,0,2,WorldTypes.Tile.CLEAN_FLOOR]],"complete":true}})
	assert(world.map_summary.records.size() == 8 and stream.has_coverage(Rect2i(-20,-20,40,40)))
	var original = world.map_summary.bounds
	var shifted = original.grow(128)
	var revision = world.map_summary.revision
	assert(not world.map_summary.install(shifted,world.map_summary.records.duplicate(),"moved"))
	assert(world.map_summary.revision == revision and stream.has_coverage(shifted) and world.map_summary.token == "moved",
		"panning over the same edits advances coverage without discarding cached charts")
	world.map_summary.install(original,world.map_summary.records,"stable")
	world.install_chunk(Vector2i(-1,-1),WorldChunkData.new())
	world.unload_chunk(Vector2i(-1,-1))
	assert(world.chunks.is_empty() and world.map_summary.records.size() == 8,"Terrain eviction retains authoritative map edits")
	stream.invalidate()
	stream._process(0.0)
	var refresh: Dictionary = network.sent[-1]
	assert(refresh.known_revision == "stable")
	stream.receive({"type":"result","id":refresh.id,"ok":false,"code":"conflict"})
	assert(world.map_summary.records.size() == 8,"A contended traversal retains the last complete summary")
	stream._next_at = 0
	stream._process(0.0)
	var obsolete: String = network.sent[-1].id
	stream.request_view(Rect2i(10000,10000,500,500))
	stream._process(0.0)
	var current: String = network.sent[-1].id
	stream.receive({"type":"result","id":obsolete,"ok":false})
	assert(stream._pending == current,"A new view fences responses for old bounds")
	stream.receive({"type":"result","id":current,"ok":true,"value":{
		"bounds":network.sent[-1].bounds,"revision":"bad","records":[[0,0,2,5]],"complete":true}})
	assert(stream.last_error == ERR_INVALID_DATA and world.map_summary.token == "stable","Out-of-window records are rejected atomically")
	stream.free()
	var finite = MapSummaryStream.new()
	finite.bind_world(WorldData.new(64,12345),network)
	finite.request_view(Rect2i(5,5,20,20))
	assert(finite._windows.size() == 1 and finite._windows[0].bounds.encloses(Rect2i(5,5,20,20)),"finite fixture summaries retain a typed, unwrapped window")
	finite.free()
	network.free()
	print("MAP_SUMMARY_RESULT: PASS; atomic pages, stale fencing, residency independence, bounds validation")
	quit()
