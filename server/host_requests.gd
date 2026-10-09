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
				r.value.caches = {"regions": WorldRegions.stats(), "geometry": IslandGeometry.stats(), "decoration": OceanTerrain.stats()}
			callback.call(r))
		return
	if not s.serving or not request.get("domain") is String or not DataChecks.integer(request.get("epoch"), 1, 9007199254740991):
		callback.call(GameProtocol.failure("unavailable", "Host unavailable or invalid ownership"))
		return
	var action = request.get("action", "")
	if action == "command" and not GameProtocol.command_shape(request.get("command")):
		callback.call(GameProtocol.failure("invalid_request", "Invalid command"))
		return
	var requested_position: Variant = request.get("command", {}).get("position") if request.get("command") is Dictionary else null
	var requested_coords: Variant = request.get("coords")
	var planning_cell: Variant = Vector2i(requested_coords[0], requested_coords[1]) if action == "chunk" and s.gateway.valid_coords(requested_coords) else null
	if action == "command" and DataChecks.pair(requested_position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		planning_cell = WorldData.chunk_at(Vector2i(requested_position[0], requested_position[1]))
	if planning_cell != null and s.domain_planning.prepare(planning_cell, func(ok):
		if ok:
			host_request(request, callback)
		else:
			callback.call(GameProtocol.failure("busy", "Domain planning is busy; retry"))):
		return
	if action == "chunk":
		if not s.gateway.valid_coords(request.get("coords")):
			callback.call(GameProtocol.failure("invalid_request", "Invalid chunk"))
			return
		var coords = Vector2i(request.coords[0], request.coords[1])
		if s.atlas.domain_for_chunk(coords) != request.domain:
			callback.call(GameProtocol.failure("invalid_request", "Chunk belongs to a different domain"))
			return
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
		if not DataChecks.pair(command.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
			callback.call(GameProtocol.failure("invalid_request", "Invalid command position"))
			return
		var cell = Vector2i(command.position[0], command.position[1])
		var coords = WorldData.chunk_at(cell)
		if s.atlas.domain_for_chunk(coords) != request.domain:
			callback.call(GameProtocol.failure("invalid_request", "Command belongs to a different domain"))
			return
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
