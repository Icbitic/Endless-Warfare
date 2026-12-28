class_name HostRequests
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var s: Node:
	get: return _server.get_ref()


func _init(server: Node):
	_server = weakref(server)

func host_request(request: Dictionary, callback: Callable):
	if request.get("action") == "metrics":
		s.requests.db({"op": "metrics"}, func(r):
			if r.ok:
				r.value.generation = s.generation_budget.stats()
				r.value.caches = {"regions": WorldRegions.stats(), "geometry": IslandGeometry.stats(), "decoration": OceanTerrain.stats(), "terrain": s.terrain.stats()}
			callback.call(r))
		return
	if not s.serving or not request.get("domain") is String or not DataChecks.integer(request.get("epoch"), 1, 9007199254740991):
		callback.call(GameProtocol.failure("unavailable", "Host unavailable or invalid ownership"))
		return
	var action = request.get("action", "")
	if action == "command" and not GameProtocol.command_shape(request.get("command")):
		callback.call(GameProtocol.failure("invalid_request", "Invalid command"))
		return
	# Only authenticated cluster peers reach this boundary. The gateway resolves
	# geographic ownership once; native storage independently fences the routed
	# host/epoch and checks player permissions. Replanning here used to double
	# cold water latency and compete with the terrain this host must produce.
	if action == "chunk":
		if not GameProtocol.chunk_coords(request.get("coords")):
			callback.call(GameProtocol.failure("invalid_request", "Invalid chunk"))
			return
		var coords = Vector2i(request.coords[0], request.coords[1])
		s.terrain.request(coords, func(chunk):
			if chunk == null:
				callback.call(GameProtocol.failure("busy", "Terrain generation is busy"))
				return
			s.requests.db({"op": "actor", "action": "chunk_edits", "chunk": [coords.x, coords.y], "domain": request.domain, "epoch": request.epoch}, func(r):
				if r.ok:
					var state: Dictionary = r.value.state
					r.value = {"chunk": ChunkCodec.encode(ChunkCodec.copy_with_edits(chunk, coords, state.edits)), "epoch": r.value.epoch, "version": r.value.version}
				callback.call(r)))
	elif action == "command":
		var command: Dictionary = request.get("command", {})
		if not WorldGeography.valid_cell(command.get("position")):
			callback.call(GameProtocol.failure("invalid_request", "Invalid command position"))
			return
		var cell = Vector2i(command.position[0], command.position[1])
		var coords = WorldData.chunk_at(cell)
		s.terrain.request(coords, func(chunk):
			if chunk == null:
				callback.call(GameProtocol.failure("busy", "Terrain generation is busy"))
				return
			var native_request = request.duplicate(true)
			native_request.op = "actor"
			native_request.ground = chunk.get_cell(cell - coords * 32, 0)
			s.requests.db(native_request, callback))
	elif action in ["snapshot", "transfer"]:
		var native_request = request.duplicate(true)
		native_request.op = "actor"
		s.requests.db(native_request, callback)
	else:
		callback.call(GameProtocol.failure("invalid_request", "Unknown host action"))
