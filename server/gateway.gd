class_name GatewayRouter
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var s: Node:
	get: return _server.get_ref()


func _init(server: Node):
	_server = weakref(server)

func route(domain: String, request: Dictionary, callback: Callable, attempt: int = 0):
	s.requests.db({"op": "ensure", "domain": domain}, func(placement):
		if not placement.ok:
			callback.call(placement)
			return
		var d: Dictionary = placement.value
		var routed = request.duplicate(true)
		routed.domain = domain
		routed.epoch = d.epoch
		s.transport.rpc(d.endpoint, str(d.host) + ":" + str(d.boot), routed, func(r):
			if not r.get("ok", false) and attempt < 2 and r.get("code") == "fenced":
				route(domain, request, callback, attempt + 1)
			else:
				callback.call(r)))

func valid_coords(value: Variant) -> bool:
	var limit = WorldTypes.OCEAN_COORD_LIMIT / 32 - 1
	return DataChecks.pair(value, -limit, limit, true)

func result(p: Dictionary, id: Variant, result: Dictionary):
	var response = result.duplicate()
	response.erase("request_id")
	response.erase("op")
	response.type = "result"
	response.id = str(id)
	p.wire.send(response)

func client_request(p: Dictionary, message: Dictionary):
	if message.type == "command":
		var command: Variant = message.get("command")
		if not message.get("id") is String or message.id.is_empty() or message.id.length() > 128 or not GameProtocol.command_shape(command) or command.get("type") != "place_tile" or not DataChecks.pair(command.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true) or not DataChecks.integer(command.get("tile"), 0, ContentCatalog.built_in().count() - 1):
			result(p, message.get("id", ""), GameProtocol.failure("invalid_request", "Invalid construction command"))
			return
	if message.type in ["command", "chunk"] and p.inflight >= 24:
		result(p, message.get("id", ""), GameProtocol.failure("busy", "Request budget exceeded; retry"))
		return
	var requested_position: Variant = message.get("command", {}).get("position") if message.get("command") is Dictionary else null
	var requested_coords: Variant = message.get("coords") if message.type == "chunk" else null
	if valid_coords(requested_coords):
		if prepare_geography(p, Vector2i(requested_coords[0], requested_coords[1]), func(): client_request(p, message), func(r): result(p, message.get("id", ""), r)):
			return
	elif message.type == "command" and DataChecks.pair(requested_position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		if prepare_geography(p, WorldData.chunk_at(Vector2i(requested_position[0], requested_position[1])), func(): client_request(p, message), func(r): result(p, message.get("id", ""), r)):
			return
	if message.type == "ping":
		p.wire.send({"type": "pong"})
	elif message.type == "unsubscribe" and message.get("chunks") is Array and message.chunks.size() <= s.MAX_SUBSCRIPTIONS:
		for coords in message.chunks:
			if valid_coords(coords):
				p.subscriptions.erase("%d:%d" % [coords[0], coords[1]])
	elif message.type == "chunk" and valid_coords(message.get("coords")):
		var coords = Vector2i(message.coords[0], message.coords[1])
		var key = "%d:%d" % [coords.x, coords.y]
		if p.subscriptions.size() >= s.MAX_SUBSCRIPTIONS and not p.subscriptions.has(key):
			result(p, message.get("id", key), GameProtocol.failure("invalid_request", "Subscription budget exceeded"))
			return
		var domain = s.atlas.domain_for_chunk(coords)
		p.subscriptions[key] = domain
		p.inflight += 1
		route(domain, {"action": "chunk", "coords": [coords.x, coords.y]}, func(r):
			p.inflight -= 1
			if p.subscriptions.get(key) != domain:
				return
			if r.get("ok", false):
				p.wire.send({"type": "chunk", "coords": [coords.x, coords.y], "domain": domain, "epoch": r.value.epoch, "version": r.value.version, "chunk": r.value.chunk})
			else:
				result(p, message.get("id", key), r))
	elif message.type == "command":
		var command: Dictionary = message.command
		command = {"type": "place_tile", "position": [int(command.position[0]), int(command.position[1])], "tile": int(command.tile)}
		var cell = Vector2i(command.position[0], command.position[1])
		var domain = s.atlas.domain_for_chunk(WorldData.chunk_at(cell))
		p.inflight += 1
		route(domain, {"action": "command", "command": command, "command_id": message.id, "player": p.player}, func(r):
			p.inflight -= 1
			if r.get("ok", false) and r.get("value") is Dictionary:
				r.value = r.value.get("result", {})
			result(p, message.id, r))
	else:
		result(p, message.get("id", ""), GameProtocol.failure("invalid_request", "Unknown or invalid request"))

func admin_request(p: Dictionary, message: Dictionary):
	var op = message.get("op", "")
	var id = message.get("id", "")
	var position: Variant = message.get("position")
	if op in ["spawn_entity", "transfer_entity"] and DataChecks.pair(position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		if prepare_geography(p, WorldData.chunk_at(Vector2i(position[0], position[1])), func(): admin_request(p, message), func(r): result(p, id, r)):
			return
	match op:
		"metrics":
			s.requests.db({"op": "status", "host_cursor": str(message.get("host_cursor", ""))}, func(r):
				if not r.ok:
					result(p, id, r)
					return
				var hosts: Array = r.value.hosts.filter(func(h): return h.live)
				var metrics = {"remaining": hosts.size(), "results": {}, "next_host_cursor": r.value.get("next_host_cursor", "")}
				if hosts.is_empty():
					result(p, id, {"ok": true, "value": {}, "next_host_cursor": metrics.next_host_cursor})
				for host in hosts:
					s.transport.rpc(host.endpoint, str(host.id) + ":" + str(host.boot), {"action": "metrics"}, func(done):
						metrics.results[host.id] = done.get("value", {"error": done.get("error", "unavailable")})
						metrics.remaining -= 1
						if metrics.remaining == 0:
							result(p, id, {"ok": true, "value": metrics.results, "next_host_cursor": metrics.next_host_cursor})))
		"status":
			s.requests.db({"op": "status", "host_cursor": str(message.get("host_cursor", "")), "domain_cursor": str(message.get("domain_cursor", "")), "transfer_cursor": str(message.get("transfer_cursor", ""))}, func(r): result(p, id, r))
		"ensure", "migrate":
			if not message.get("domain") is String or message.domain.length() > 128:
				result(p, id, GameProtocol.failure("invalid_request", "Domain required"))
				return
			var request = {"op": op, "domain": message.domain, "admin": true}
			if message.has("destination_host"):
				request.destination_host = message.destination_host
			s.requests.db(request, func(r):
				if r.ok and op == "migrate":
					broadcast({"domain": message.domain, "version": r.value.version, "epoch": r.value.epoch, "payload": {"kind": "resync"}})
				result(p, id, r))
		"snapshot":
			route(str(message.get("domain", "")), {"action": "snapshot", "edit_cursor": str(message.get("edit_cursor", "")), "entity_cursor": str(message.get("entity_cursor", ""))}, func(r): result(p, id, r))
		"spawn_entity":
			if not DataChecks.pair(message.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
				result(p, id, GameProtocol.failure("invalid_request", "Position required"))
				return
			var cell = Vector2i(message.position[0], message.position[1])
			var domain = s.atlas.domain_for_chunk(WorldData.chunk_at(cell))
			route(domain, {"action": "command", "admin": true, "player": "administrator", "command_id": str(id), "command": {"type": "spawn_entity", "id": message.get("entity", ""), "position": [cell.x, cell.y], "inventory": inventory(message.get("inventory", {}))}}, func(r): result(p, id, r))
		"transfer_entity":
			if not DataChecks.pair(message.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true) or not message.get("source") is String:
				result(p, id, GameProtocol.failure("invalid_request", "Source and destination position required"))
				return
			var destination = s.atlas.domain_for_chunk(WorldData.chunk_at(Vector2i(message.position[0], message.position[1])))
			s.requests.db({"op": "ensure", "domain": destination}, func(placement):
				if not placement.ok:
					result(p, id, placement)
					return
				route(message.source, {"action": "transfer", "admin": true, "transfer_id": str(id), "entity": message.get("entity", ""), "destination": destination, "position": [int(message.position[0]), int(message.position[1])], "prepare_only": message.get("prepare_only", false)}, func(r): result(p, id, r)))
		_:
			result(p, id, GameProtocol.failure("invalid_request", "Unknown administration operation"))

func broadcast(record: Dictionary):
	for p in s.transport.peers.values():
		if p.kind == "client" and record.domain in p.subscriptions.values():
			p.wire.send({"type": "event", "domain": record.domain, "version": record.version, "epoch": record.epoch, "payload": record.payload})

func prepare_geography(p: Dictionary, coords: Vector2i, ready: Callable, failed: Callable) -> bool:
	if p.get("planning", 0) >= 24:
		failed.call(GameProtocol.failure("busy", "Domain planning budget exceeded"))
		return true
	p.planning = p.get("planning", 0) + 1
	var deferred = s.domain_planning.prepare(coords, func(ok):
		p.planning -= 1
		if p.wire.closed:
			return
		if ok:
			ready.call()
		else:
			failed.call(GameProtocol.failure("busy", "Domain planning is busy; retry")))
	if not deferred:
		p.planning -= 1
	return deferred

func inventory(value: Variant) -> Dictionary:
	if not value is Dictionary or value.size() > 256:
		return {"invalid": -1}
	var result = {}
	for key in value:
		if not DataChecks.integer(value[key], 0, 1000000000):
			return {"invalid": -1}
		result[key] = int(value[key])
	return result
