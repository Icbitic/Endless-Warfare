extends SceneTree

class TestTerrain extends RefCounted:
	var chunk = WorldChunkData.new()
	var calls = 0
	func request(_coords: Vector2i, callback: Callable) -> void:
		calls += 1
		callback.call(chunk)

class TestRequests extends RefCounted:
	var calls: Array[Dictionary] = []
	func db(request: Dictionary, callback: Callable) -> void:
		calls.append(request)
		if request.epoch != 3:
			callback.call(GameProtocol.failure("fenced", "Ownership moved"))
		elif request.action == "chunk_edits":
			callback.call({"ok": true, "value": {"epoch": 3, "version": 4, "state": {"edits": {"65:97:2": WorldTypes.Tile.CLEAN_FLOOR}}}})
		else:
			callback.call({"ok": true, "value": {"epoch": 3, "version": 5}})

class TestHost extends Node:
	# Deliberately owns no atlas, gateway or domain planner.
	var serving = true
	var terrain = TestTerrain.new()
	var requests = TestRequests.new()

func _initialize() -> void:
	var server = TestHost.new()
	server.terrain.chunk.set_cell(Vector2i.ONE, 0, WorldTypes.Tile.LAND)
	var host = HostRequests.new(server)
	var replies: Array[Dictionary] = []
	var receive = func(value): replies.append(value)
	host.host_request({"action": "chunk", "domain": "island:routed", "epoch": 3, "coords": [2, 3]}, receive)
	assert(replies.size() == 1 and replies.back().ok)
	var chunk = ChunkCodec.decode(replies.back().value.chunk)
	assert(chunk.get_cell(Vector2i.ONE, 2) == WorldTypes.Tile.CLEAN_FLOOR)
	assert(server.terrain.chunk.get_cell(Vector2i.ONE, 2) == -1)
	assert(server.requests.calls.back().action == "chunk_edits")
	host.host_request({"action": "command", "domain": "island:routed", "epoch": 3, "player": "owner", "command_id": "current", "command": {"type": "place_tile", "position": [65, 97], "tile": WorldTypes.Tile.CLEAN_FLOOR}}, receive)
	assert(replies.back().ok and server.requests.calls.back().ground == WorldTypes.Tile.LAND)
	assert(server.requests.calls.back().op == "actor" and server.requests.calls.back().player == "owner")
	host.host_request({"action": "chunk", "domain": "island:routed", "epoch": 2, "coords": [2, 3]}, receive)
	assert(not replies.back().ok and replies.back().code == "fenced")
	var terrain_calls = server.terrain.calls
	host.host_request({"action": "chunk", "domain": "island:routed", "epoch": 3, "coords": [1e20, 0]}, receive)
	assert(replies.back().code == "invalid_request" and server.terrain.calls == terrain_calls)
	server.free()
	print("HOST_REQUESTS_RESULT: PASS")
	quit()
