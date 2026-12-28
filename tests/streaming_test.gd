extends SceneTree

class TestNetwork extends ClientNetwork:
	var sent: Array[Dictionary] = []
	func send(message: Dictionary) -> bool:
		sent.append(message.duplicate(true))
		return true

class TestWire extends RefCounted:
	var closed = false
	var sent: Array[Dictionary] = []
	func send(message: Dictionary) -> bool:
		sent.append(message)
		return true

class TestPlanning extends RefCounted:
	var ready = false
	var callbacks: Array[Callable] = []
	func prepare(_coords: Vector2i, callback: Callable, _alive: Callable = Callable()) -> bool:
		if ready: return false
		callbacks.append(callback)
		return true
	func complete() -> void:
		ready = true
		var copied = callbacks.duplicate()
		callbacks.clear()
		for callback in copied: callback.call(true)

class TestAtlas extends RefCounted:
	func domain_for_chunk(_coords: Vector2i) -> String: return "ocean:test"

class TestServer extends Node:
	const MAX_SUBSCRIPTIONS = 192
	var domain_planning = TestPlanning.new()
	var atlas = TestAtlas.new()

class TestGateway extends GatewayRouter:
	var routed = 0
	var callback: Callable
	func route(_domain: String, _request: Dictionary, done: Callable, _attempt: int = 0, _alive: Callable = Callable()) -> void:
		routed += 1
		callback = done

var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("STREAMING: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var world = WorldData.new(0, 12345)
	world.generation_info = {"streaming": ProceduralTerrain.descriptor()}
	var interest = ChunkInterest.new()
	var view = Rect2i(-48, -32, 96, 64)
	interest.update(view, world, 96, TerrainStream.MAX_DESIRED)
	check(interest.view.has_point(interest.meshes[0]), "visible meshes precede speculative prefetch")
	check(interest.meshes.size() == interest.view.grow(1).get_area() and interest.terrain.size() == interest.view.grow(2).get_area(), "stationary destinations need a caster ring and its terrain halo")
	var revision = interest.revision
	check(not interest.update(view, world, 96, TerrainStream.MAX_DESIRED) and interest.revision == revision, "stationary demand does no repeated sort or subscription work")
	for step in range(80):
		view.position = Vector2i(step * 48, -step * 16)
		interest.update(view, world, 96, TerrainStream.MAX_DESIRED, 0.05)
		check(interest.meshes.size() <= 96 and interest.terrain.size() <= TerrainStream.MAX_DESIRED, "rapid travel respects both residency budgets")
		var speculative = false
		for coords in interest.meshes:
			if not interest.view.grow(1).has_point(coords): speculative = true
			else: check(not speculative,"visible neighbours finish before speculative corridor meshes")
			for offset in ChunkInterest.HALO:
				check(interest.terrain_set.has(coords + offset), "every mesh dependency is admitted with its chunk")
	check(interest.lead.x > 0 and interest.lead.y < 0, "lookahead follows camera travel")
	interest.update(Rect2i(100000, -800000, 96, 64), world, 96, 160, 0.05)
	check(interest.lead == Vector2i.ZERO, "teleports discard the old movement prediction")
	interest.reset()
	interest.update(Rect2i(0,0,60,38),world,96,TerrainStream.MAX_DESIRED)
	interest.update(Rect2i(160,0,60,38),world,96,TerrainStream.MAX_DESIRED,.016)
	check(interest.lead == Vector2i.ZERO,"a jump beyond a close camera view does not create a speculative high-speed corridor")
	interest.reset()
	interest.update(Rect2i(-32,-32,64,64),world,96,TerrainStream.MAX_DESIRED)
	interest.update(Rect2i(-48,-48,96,96),world,96,TerrainStream.MAX_DESIRED,0.05)
	check(interest.zoom_lead.x > 0 and interest.zoom_lead.y > 0, "zooming out prefetches the expanding camera edges")
	for frame in range(90):
		interest.update(Rect2i(-48,-48,96,96),world,96,TerrainStream.MAX_DESIRED,1.0/60.0)
	check(interest.zoom_lead == Vector2i.ZERO and interest.meshes.size() == interest.view.grow(1).get_area(), "zoom prediction releases speculative chunks after the camera settles")
	interest.update(Rect2i(10000,10000,192,128),world,96,TerrainStream.MAX_DESIRED,1.0/60.0)
	check(interest.lead == Vector2i.ZERO and interest.zoom_lead == Vector2i.ZERO,"a jump with a zoom starts a fresh prediction at the destination")
	check(interest.meshes.size() <= 96 and interest.terrain.size() <= TerrainStream.MAX_DESIRED, "zoom lookahead retains bounded residency")
	interest.update(Rect2i(10100,10064,0,0),world,96,TerrainStream.MAX_DESIRED,1.0/60.0)
	interest.update(Rect2i(10070,10045,60,38),world,96,TerrainStream.MAX_DESIRED,1.0/60.0)
	check(interest.lead == Vector2i.ZERO and interest.zoom_lead == Vector2i.ZERO, "an overview return starts stationary")
	check(interest.terrain.size() == interest.view.grow(2).get_area(), "a fresh arrival requests only the view and its two dependencies")
	check(ChunkInterest.coverage_fits(Rect2i(0,0,300,180),world,96,192), "ordinary detailed view fits the complete mesh and terrain budgets")
	check(not ChunkInterest.coverage_fits(Rect2i(-13,-7,400,250),world,96,192), "overview is required before visible mesh coverage exceeds the cache")
	check(not ChunkInterest.coverage_fits(Rect2i(0,0,300,180),world,96,50), "coverage checks include the terrain dependency halo")
	interest.reset()
	interest.update(Rect2i(26,26,60,38),world,96,TerrainStream.MAX_DESIRED)
	check(interest.meshes.find(Vector2i(1,2)) < interest.meshes.find(Vector2i(3,1)),"roots just below the camera precede side chunks several cells offscreen")
	var finite = WorldData.new(40)
	interest.update(Rect2i(-32, -32, 96, 96), finite, 16, 24)
	check(interest.terrain.size() == 4 and interest.meshes.size() == 4, "finite authoring buffers have no impossible external halo dependencies")

	var network = TestNetwork.new()
	network.ready_for_commands = true
	var stream = TerrainStream.new()
	stream.bind_world(world, network)
	interest.update(Rect2i(0, 0, 64, 64), world, 8, 24)
	stream.request_view(interest)
	stream._process(0.0)
	var coords = stream.desired[0]
	var old_id: String = stream.pending[coords].id
	var alternate = ChunkInterest.new()
	alternate.update(Rect2i(32000,32000,32,32),world,1,9)
	alternate.revision = interest.revision
	stream.request_view(alternate)
	check(stream.desired == alternate.terrain, "switching detail and destination interest cannot collide on a revision number")
	stream.request_view(interest)
	stream._credits = 16.0
	stream._process(0.0)
	old_id = stream.pending[coords].id
	interest.update(Rect2i(32000, 32000, 64, 64), world, 8, 24)
	stream.request_view(interest)
	check(stream.pending.is_empty() and network.sent.back().type == "unsubscribe", "pan cancellation frees admission before another request is sent")
	interest.update(Rect2i(0, 0, 64, 64), world, 8, 24)
	stream.request_view(interest)
	stream._credits = 16.0
	stream._process(0.0)
	var current_id: String = stream.pending[coords].id
	check(current_id != old_id, "revisiting a coordinate has a distinct attempt identity")
	stream.receive({"type": "result", "id": old_id, "ok": false, "code": "busy"})
	stream.receive({"type": "chunk", "id": old_id})
	check(stream.pending[coords].id == current_id, "late failures and snapshots cannot consume a newer request")
	var chunk = WorldChunkData.new()
	var snapshot = {"type": "chunk", "id": current_id, "coords": [coords.x, coords.y], "domain": "ocean:test", "epoch": 1, "version": 0, "chunk": ChunkCodec.encode(chunk)}
	stream.receive(snapshot)
	check(world.chunks.has(coords) and not stream.pending.has(coords), "matching authoritative snapshot completes the current request")
	var world_revision = world.revision
	stream.receive({"type": "event", "domain": "ocean:test", "epoch": 1, "version": 1})
	stream._credits = 16.0
	stream._process(0.0)
	snapshot.id = stream.pending[coords].id
	snapshot.version = 1
	stream.receive(snapshot)
	check(world.revision == world_revision, "unchanged resynchronization does not invalidate nine meshes")
	var other = stream.pending.keys()[0]
	stream.receive({"type": "result", "id": stream.pending[other].id, "ok": false, "code": "busy"})
	check(stream._retry.has(other) and not stream._retry.has(coords), "backoff is local to the failed chunk")
	interest.update(Rect2i(64000, 64000, 64, 64), world, 8, 24)
	stream.request_view(interest)
	check(world.chunks.has(coords) and stream.metadata[coords].stale, "backtracking keeps bounded inactive snapshots available")
	for index in range(TerrainStream.MAX_CHUNKS + 16):
		var at = Vector2i(-index - 1, 0)
		world.chunks[at] = WorldChunkData.new()
		stream.metadata[at] = {"domain": "ocean:test", "used": index, "stale": true, "subscribed": false}
	stream._evict()
	check(stream.metadata.size() <= TerrainStream.MAX_CHUNKS and world.chunks.size() <= TerrainStream.MAX_CHUNKS, "inactive cache has a hard residency limit")
	stream.free()
	network.free()

	# Cached neighbours remain usable while renewing their subscription. An
	# uncovered dependency must fit in the first request window even if many
	# cached entries occur ahead of it. Known server edits stay urgent too.
	var priority_world = WorldData.new(0,99)
	priority_world.generation_info = {"streaming":ProceduralTerrain.descriptor()}
	var priority_interest = ChunkInterest.new()
	priority_interest.update(Rect2i(0,0,64,64),priority_world,16,TerrainStream.MAX_DESIRED)
	var priority_network = TestNetwork.new()
	priority_network.ready_for_commands = true
	var priority_stream = TerrainStream.new()
	priority_stream.bind_world(priority_world,priority_network)
	for at in priority_interest.terrain:
		priority_world.chunks[at] = WorldChunkData.new()
		priority_stream.metadata[at] = {"domain":"ocean:test","epoch":1,"version":0,"used":0,"stale":true,"subscribed":false}
	var missing = priority_interest.terrain.back()
	var edited = priority_interest.terrain.front()
	priority_world.chunks.erase(missing)
	priority_stream.metadata.erase(missing)
	priority_stream.metadata[edited].subscribed = true
	priority_stream.request_view(priority_interest)
	priority_stream._process(0.0)
	check(priority_stream.pending.has(missing) and priority_stream.pending.has(edited),"missing terrain and authoritative edits precede cached subscription renewal")
	check(priority_stream.pending.size() == TerrainStream.MAX_INFLIGHT,"request prioritization retains the concurrency cap")
	priority_stream.free()
	priority_network.free()

	var server = TestServer.new()
	var gateway = TestGateway.new(server)
	var peer = {"wire": TestWire.new(), "chunk_requests": {}, "subscriptions": {}, "inflight": 0}
	gateway.client_request(peer, {"type": "chunk", "id": "first", "coords": [0, 0]})
	check(peer.planning == 1 and gateway.routed == 0, "cold request records identity before entering planning")
	gateway.client_request(peer, {"type": "unsubscribe", "chunks": [[0, 0]]})
	server.domain_planning.complete()
	check(peer.planning == 0 and gateway.routed == 0 and peer.subscriptions.is_empty(), "cancelled planning cannot resurrect a subscription")
	gateway.client_request(peer, {"type": "chunk", "id": "second", "coords": [0, 0]})
	check(gateway.routed == 1 and peer.inflight == 1, "current cached planning advances to host routing")
	gateway.client_request(peer, {"type": "unsubscribe", "chunks": [[0, 0]]})
	gateway.callback.call({"ok": true, "value": {"epoch": 1, "version": 0, "chunk": {}}})
	check(peer.inflight == 0 and peer.wire.sent.is_empty(), "cancelled host reply releases admission without sending obsolete terrain")
	gateway.client_request(peer, {"type": "chunk", "id": "third", "coords": [0, 0]})
	gateway.callback.call({"ok": true, "value": {"epoch": 1, "version": 0, "chunk": {}}})
	check(peer.wire.sent.back().id == "third", "gateway preserves the exact request identity")
	server.free()
	print("STREAMING_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)
