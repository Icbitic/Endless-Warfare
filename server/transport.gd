class_name ServerTransport
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var s: Node:
	get: return _server.get_ref()
var peers: Dictionary = {}
var links: Dictionary = {}
var _home_cursor: int = 0

func _init(server: Node):
	_server = weakref(server)

func add_peer(wire: FrameConnection, kind: String = "pending") -> Dictionary:
	var p = {"id": s.requests.id(), "wire": wire, "kind": kind, "created": Time.get_ticks_msec(), "player": "", "subscriptions": {}, "chunk_requests": {}, "inflight": 0,
		"rate_at": Time.get_ticks_msec(), "rate_count": 0}
	peers[p.id] = p
	return p

func link(endpoint: Dictionary, key: String) -> Dictionary:
	if links.has(key) and not links[key].wire.closed:
		return links[key]
	var wire = FrameConnection.new()
	if peers.size() >= s.MAX_PEERS:
		wire.close("Connection budget exceeded")
		return {"wire": wire, "id": ""}
	if endpoint.get("tls", false):
		wire.use_tls(TLSOptions.client(s.trusted_chain), false, endpoint.get("tls_name", endpoint.address))
	elif endpoint.address not in ["127.0.0.1", "::1", "localhost"]:
		wire.close("Remote cluster links require TLS")
	wire.connect_to(endpoint.address, int(endpoint.port))
	var p = add_peer(wire, "internal_out")
	p.link_key = key
	links[key] = p
	wire.send({"type": "internal", "secret": s.config.secret})
	return p

func rpc(endpoint: Dictionary, key: String, request: Dictionary, callback: Callable):
	var p = link(endpoint, key)
	var id = s.requests.id()
	s.requests.callbacks[id] = {"callback": callback, "deadline": Time.get_ticks_msec() + 45000, "link": p.id}
	if not p.wire.send({"type": "rpc", "id": id, "request": request}):
		s.requests.complete(id, GameProtocol.failure("unavailable", "Simulation host unavailable"))

func same_secret(value: Variant) -> bool:
	if not value is String or value.length() != s.config.secret.length():
		return false
	var difference = 0
	var a = value.to_utf8_buffer()
	var b = s.config.secret.to_utf8_buffer()
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		difference |= a[i] ^ b[i]
	return difference == 0

func receive(p: Dictionary, message: Dictionary):
	if not message.get("type") is String or message.type.length() > 32 or message.has("id") and (not message.id is String or message.id.length() > 128):
		p.wire.close("Message type required")
		return
	if Time.get_ticks_msec() - p.rate_at > 1000:
		p.rate_at = Time.get_ticks_msec()
		p.rate_count = 0
	p.rate_count += 1
	if p.rate_count > (1000 if p.kind in ["internal", "internal_out"] else 160):
		p.wire.close("Rate limit exceeded")
		return
	if p.kind == "pending":
		if not s.serving:
			p.wire.close("Server starting")
			return
		if message.type in ["internal", "admin"] and same_secret(message.get("secret")):
			p.kind = message.type
			p.wire.send({"type": "authenticated"})
		elif s.config.role == "control" and message.type == "hello" and message.get("protocol") == s.PROTOCOL and message.get("credential") is String and message.credential.length() == 64 and message.credential.is_valid_hex_number(false):
			p.kind = "joining"
			p.player = message.credential.sha256_text()
			claim_peer(p)
		else:
			p.wire.close("Authentication failed")
		return
	if message.type == "authenticated" and p.kind == "internal_out":
		return
	if message.type == "reply" and p.kind in ["internal", "internal_out"] and message.get("id") is String:
		s.requests.complete(message.id, message)
		return
	if p.kind == "internal" and message.type == "rpc" and message.get("id") is String and message.get("request") is Dictionary:
		if s.config.role == "host":
			s.host_requests.host_request(message.request, func(r):
				r.type = "reply"
				r.id = message.id
				p.wire.send(r))
		else:
			var request: Dictionary = message.request
			if request.get("action") == "events" and request.get("records") is Array and request.records.size() <= 64:
				for record in request.records:
					s.gateway.broadcast(record)
				p.wire.send({"type": "reply", "id": message.id, "ok": true})
		return
	if s.config.role != "control":
		p.wire.close("Only the gateway accepts players")
		return
	if p.kind == "admin" and message.type == "admin":
		s.gateway.admin_request(p, message)
	elif p.kind == "client":
		s.gateway.client_request(p, message)
	else:
		p.wire.close("Unexpected message")

func claim_peer(p: Dictionary):
	if p.wire.closed:
		return
	# Homes are permanent. Skip only regions the store has exhausted, and
	# start over at the persisted page after a gateway restart.
	var cursor = _home_cursor
	var page: int = cursor / DomainAtlas.HOME_PAGE_SIZE
	var offset = cursor % DomainAtlas.HOME_PAGE_SIZE
	var partial = offset + 1 < DomainAtlas.HOME_PAGE_SIZE
	s.home_planning.request(cursor, func(candidates):
		if p.wire.closed:
			return
		if candidates == null:
			p.wire.send({"type": "rejected", "error": "Home planning is busy; reconnect to retry"})
			return
		s.requests.db({"op": "claim", "player": p.player, "page": page, "candidates": candidates, "partial": partial}, func(r):
			if r.ok and r.value.has("next_page"):
				var next_page = int(r.value.next_page)
				if next_page >= DomainAtlas.HOME_PAGE_COUNT:
					# Keep the cursor valid so returning players can still rejoin.
					p.wire.send({"type":"rejected","error":"All habitable islands in this world have been claimed"})
					return
				_home_cursor = maxi(_home_cursor, cursor+1 if next_page == page else next_page * DomainAtlas.HOME_PAGE_SIZE)
				claim_peer(p)
			elif r.ok and r.value.has("island"):
				p.kind = "client"
				p.wire.send({"type": "welcome", "manifest": s.manifest, "home": r.value, "player": p.player})
			else:
				p.wire.send({"type": "rejected", "error": r.get("error", "Home planning is busy; reconnect to retry")})))

func poll():
	while s.listener.is_connection_available():
		var socket = s.listener.take_connection()
		if peers.size() >= s.MAX_PEERS:
			socket.disconnect_from_host()
		else:
			var connection = FrameConnection.new(socket)
			if s.tls_options:
				connection.use_tls(s.tls_options, true)
			add_peer(connection)
	for id in peers.keys():
		if not peers.has(id):
			continue
		var p: Dictionary = peers[id]
		for message in p.wire.poll():
			receive(p, message)
		if p.wire.closed or p.kind == "pending" and Time.get_ticks_msec() - p.created > 10000:
			p.wire.close()
			peers.erase(id)
			if p.has("link_key"):
				links.erase(p.link_key)
			for request_id in s.requests.callbacks.keys():
				if s.requests.callbacks.get(request_id, {}).get("link", "") == id:
					s.requests.complete(request_id, GameProtocol.failure("unavailable", "Simulation link disconnected; retry"))

func shutdown():
	for peer in peers.values():
		peer.wire.close()
	peers.clear()
	links.clear()
