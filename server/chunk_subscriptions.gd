class_name ChunkSubscriptions
extends RefCounted

# Request identity exists before asynchronous planning. Unsubscribe invalidates
# every later stage, even when the domain has not yet been discovered.
var _gateway: WeakRef
var gateway: GatewayRouter:
	get: return _gateway.get_ref()

func _init(owner: GatewayRouter) -> void:
	_gateway = weakref(owner)

func request(peer: Dictionary, message: Dictionary) -> void:
	if not message.get("id") is String or message.id.is_empty() or message.id.length() > 128 or not WorldGeography.valid_chunk(message.get("coords")):
		gateway.result(peer, message.get("id", ""), GameProtocol.failure("invalid_request", "Chunk coordinates and request identity required"))
		return
	var coords = Vector2i(message.coords[0], message.coords[1])
	var key = "%d:%d" % [coords.x, coords.y]
	if peer.chunk_requests.size() >= gateway.s.MAX_SUBSCRIPTIONS and not peer.chunk_requests.has(key):
		gateway.result(peer, message.id, GameProtocol.failure("busy", "Subscription budget exceeded"))
		return
	peer.chunk_requests[key] = message.id
	_serve(peer, coords, key, message.id)

func unsubscribe(peer: Dictionary, chunks: Array) -> void:
	for coords in chunks:
		if WorldGeography.valid_chunk(coords):
			var key = "%d:%d" % [coords[0], coords[1]]
			peer.chunk_requests.erase(key)
			peer.subscriptions.erase(key)

func _current(peer: Dictionary, key: String, id: String) -> bool:
	return not peer.wire.closed and peer.chunk_requests.get(key) == id

func _serve(peer: Dictionary, coords: Vector2i, key: String, id: String) -> void:
	var alive = func(): return _current(peer, key, id)
	if not alive.call():
		return
	var fail = func(response):
		if alive.call():
			peer.chunk_requests.erase(key)
			peer.subscriptions.erase(key)
			gateway.result(peer, id, response)
	if gateway.prepare_geography(peer, coords, func(): _serve(peer, coords, key, id), fail, alive):
		return
	if peer.inflight >= 24:
		fail.call(GameProtocol.failure("busy", "Request budget exceeded; retry"))
		return
	var domain = gateway.s.atlas.domain_for_chunk(coords)
	peer.subscriptions[key] = domain
	peer.inflight += 1
	gateway.route(domain, {"action": "chunk", "coords": [coords.x, coords.y]}, func(response):
		peer.inflight -= 1
		if not alive.call():
			return
		if response.get("ok", false):
			peer.wire.send({"type": "chunk", "id": id, "coords": [coords.x, coords.y], "domain": domain, "epoch": response.value.epoch, "version": response.value.version, "chunk": response.value.chunk})
		else:
			fail.call(response), 0, alive)
