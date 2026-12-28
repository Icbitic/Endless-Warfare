class_name GatewayRouter
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var chunks: ChunkSubscriptions
var s: Node:
	get: return _server.get_ref()


func _init(server: Node):
	_server = weakref(server)
	chunks = ChunkSubscriptions.new(self)

func route(domain: String, request: Dictionary, callback: Callable, attempt: int = 0, alive: Callable = Callable()):
	if alive.is_valid() and not alive.call():
		callback.call(GameProtocol.failure("unavailable", "Request cancelled"))
		return
	s.requests.db({"op": "ensure", "domain": domain}, func(placement):
		if alive.is_valid() and not alive.call():
			callback.call(GameProtocol.failure("unavailable", "Request cancelled"))
			return
		if not placement.ok:
			callback.call(placement)
			return
		var d: Dictionary = placement.value
		var routed = request.duplicate(true)
		routed.domain = domain
		routed.epoch = d.epoch
		s.transport.rpc(d.endpoint, str(d.host) + ":" + str(d.boot), routed, func(r):
			if not r.get("ok", false) and attempt < 2 and r.get("code") == "fenced":
				route(domain, request, callback, attempt + 1, alive)
			else:
				callback.call(r)))

func result(p: Dictionary, id: Variant, result: Dictionary):
	var response = result.duplicate()
	response.erase("request_id")
	response.erase("op")
	response.type = "result"
	response.id = str(id)
	p.wire.send(response)

func client_request(p: Dictionary, message: Dictionary):
	if message.type == "map_summary":
		map_summary(p,message)
		return
	if message.type == "command":
		var command: Variant = message.get("command")
		if not message.get("id") is String or message.id.is_empty() or message.id.length() > 128 or not GameProtocol.command_shape(command) or command.get("type") != "place_tile" or not WorldGeography.valid_cell(command.get("position")) or not DataChecks.integer(command.get("tile"), 0, ContentCatalog.built_in().count() - 1):
			result(p, message.get("id", ""), GameProtocol.failure("invalid_request", "Invalid construction command"))
			return
	if message.type in ["command", "chunk"] and p.inflight >= 24:
		result(p, message.get("id", ""), GameProtocol.failure("busy", "Request budget exceeded; retry"))
		return
	var requested_position: Variant = message.get("command", {}).get("position") if message.get("command") is Dictionary else null
	if message.type == "command" and WorldGeography.valid_cell(requested_position):
		if prepare_geography(p, WorldData.chunk_at(Vector2i(requested_position[0], requested_position[1])), func(): client_request(p, message), func(r): result(p, message.get("id", ""), r)):
			return
	if message.type == "ping":
		p.wire.send({"type": "pong"})
	elif message.type == "unsubscribe" and message.get("chunks") is Array and message.chunks.size() <= s.MAX_SUBSCRIPTIONS:
		chunks.unsubscribe(p, message.chunks)
	elif message.type == "chunk":
		chunks.request(p, message)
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
	if op in ["spawn_entity", "transfer_entity"] and WorldGeography.valid_cell(position):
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
			if not WorldGeography.valid_cell(message.get("position")):
				result(p, id, GameProtocol.failure("invalid_request", "Position required"))
				return
			var cell = Vector2i(message.position[0], message.position[1])
			var domain = s.atlas.domain_for_chunk(WorldData.chunk_at(cell))
			route(domain, {"action": "command", "admin": true, "player": "administrator", "command_id": str(id), "command": {"type": "spawn_entity", "id": message.get("entity", ""), "position": [cell.x, cell.y], "inventory": inventory(message.get("inventory", {}))}}, func(r): result(p, id, r))
		"transfer_entity":
			if not WorldGeography.valid_cell(message.get("position")) or not message.get("source") is String:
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

func prepare_geography(p: Dictionary, coords: Vector2i, ready: Callable, failed: Callable, alive: Callable = Callable()) -> bool:
	if p.get("planning", 0) >= 24:
		failed.call(GameProtocol.failure("busy", "Domain planning budget exceeded"))
		return true
	p.planning = p.get("planning", 0) + 1
	var deferred = s.domain_planning.prepare(coords, func(ok):
		p.planning -= 1
		if p.wire.closed or alive.is_valid() and not alive.call():
			return
		if ok:
			ready.call()
		else:
			failed.call(GameProtocol.failure("busy", "Domain planning is busy; retry")), alive)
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

func map_summary(peer: Dictionary, message: Dictionary) -> void:
	var bounds: Variant = message.get("bounds")
	if not message.get("id") is String or message.id.is_empty() or not bounds is Array or bounds.size() != 4:
		result(peer,message.get("id",""),GameProtocol.failure("invalid_request","Map identity and bounds required"))
		return
	if not DataChecks.pair(bounds.slice(0,2),-GameProtocol.COORDINATE,GameProtocol.COORDINATE,true) or not DataChecks.integer(bounds[2],1,GameProtocol.MAP_SPAN) or not DataChecks.integer(bounds[3],1,GameProtocol.MAP_SPAN) or not DataChecks.pair([bounds[0]+bounds[2]-1,bounds[1]+bounds[3]-1],-GameProtocol.COORDINATE,GameProtocol.COORDINATE,true):
		result(peer,message.id,GameProtocol.failure("invalid_request","Map bounds exceed budget"))
		return
	if not WorldGeography.valid_cell(bounds.slice(0,2)) or not WorldGeography.valid_cell([bounds[0]+bounds[2]-1,bounds[1]+bounds[3]-1]):
		result(peer,message.id,GameProtocol.failure("invalid_request","Map window must use canonical world coordinates"))
		return
	var now = Time.get_ticks_msec()
	if peer.get("map_pending",false) or now < peer.get("map_after",0):
		result(peer,message.id,GameProtocol.failure("busy","Map request budget exceeded"))
		return
	peer.map_pending = true
	peer.map_after = now + 50
	var query = {"op":"map_summary","bounds":bounds}
	for field in ["revision","known_revision","cursor"]:
		if message.has(field): query[field] = message[field]
	s.requests.db(query,func(response):
		peer.map_pending = false
		if not peer.wire.closed: result(peer,message.id,response))
