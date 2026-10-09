extends Node

const PROTOCOL = 1
const MAX_PEERS = 256
const MAX_SUBSCRIPTIONS = 192
var config: Dictionary
var manifest: Dictionary
var atlas: DomainAtlas
var domain_planning: DomainPlanningService
var home_planning: HomePlanningService
var terrain: TerrainService
var kernel: ClusterKernel
var listener = TCPServer.new()
var tls_options: TLSOptions
var trusted_chain: X509Certificate
var peers: Dictionary = {}
var links: Dictionary = {}
var callbacks: Dictionary = {}
var next_id = 0
var boot = Crypto.new().generate_random_bytes(16).hex_encode()
var serving = false
var _heartbeat_at = 0
var _outbox_at = 0
var _recovery_at = 0
var _outbox_busy = false
var _recovering = false
var _versions_at = 0
var _versions_busy = false
var _maintenance_at = 0
var _known_versions: Dictionary = {}

func _ready():
	Engine.max_fps = 120
	var args = OS.get_cmdline_user_args()
	var index = args.find("--server-config")
	if index < 0 or index + 1 >= args.size():
		_fail("A server configuration file is required")
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[index + 1]))
	if not raw is Dictionary:
		_fail("Invalid server configuration")
		return
	config = raw
	if config.get("role") not in ["control", "host"] or not config.get("dsn") is String or not config.get("secret") is String or config.secret.length() < 32 or not DataChecks.integer(config.get("port"), 1024, 65535):
		_fail("Invalid role, database, port or cluster secret")
		return
	if config.has("tls_certificate"):
		var cert = X509Certificate.new()
		var key = CryptoKey.new()
		if cert.load(config.tls_certificate) != OK or key.load(config.get("tls_key", "")) != OK:
			_fail("Could not load server TLS identity")
			return
		tls_options = TLSOptions.server(key, cert)
	if config.has("tls_ca"):
		trusted_chain = X509Certificate.new()
		if trusted_chain.load(config.tls_ca) != OK:
			_fail("Could not load cluster TLS trust chain")
			return
	if config.get("bind", "127.0.0.1") not in ["127.0.0.1", "::1", "localhost"] and tls_options == null:
		_fail("Remote listeners require a TLS certificate and key")
		return
	kernel = ClusterKernel.new()
	var error = kernel.start(JSON.stringify({"dsn": config.dsn, "host": config.get("id", "") if config.role == "host" else "", "boot": boot,
		"workers": config.get("workers", 2), "database_workers": config.get("database_workers", 1 if config.role == "control" else 2), "initialize": config.role == "control"}))
	if error != OK:
		_fail("Could not start native runtime")
		return
	if listener.listen(int(config.port), config.get("bind", "127.0.0.1")) != OK:
		_fail("Could not bind server listener")
		return
	if config.role == "control":
		manifest = {"protocol": PROTOCOL, "generator": TerrainGenerationProfile.VERSION, "seed": config.get("seed", 12345),
			"profile": TerrainGenerationProfile.new().snapshot(), "content": ContentCatalog.built_in().fingerprint(), "architecture": 1}
		_db({"op": "world", "manifest": manifest}, _world_started)
	else:
		_db({"op": "manifest"}, _world_started)

func _world_started(result: Dictionary):
	if not result.ok:
		if result.get("error") == "World recipe/build differs; use a new world ID":
			print("WORLD_BUILD_MISMATCH")
		_fail(result.get("error", "World initialization failed"))
		return
	manifest = result.value
	var profile = TerrainGenerationProfile.from_dictionary(manifest.get("profile"))
	if profile == null or manifest.get("generator") != TerrainGenerationProfile.VERSION or manifest.get("protocol") != PROTOCOL or manifest.get("content") != ContentCatalog.built_in().fingerprint():
		_fail("Server build differs from the world manifest")
		return
	atlas = DomainAtlas.new(int(manifest.seed), profile)
	domain_planning = DomainPlanningService.new(atlas, int(config.get("generation_workers", 1)))
	if config.role == "host":
		terrain = TerrainService.new(int(manifest.seed), profile, int(config.get("generation_workers", 1)))
		_db({"op": "register", "host": config.id, "boot": boot, "endpoint": {"address": config.get("advertise", "127.0.0.1"), "port": config.port, "tls": tls_options != null, "tls_name": config.get("tls_name", config.get("advertise", "127.0.0.1"))}}, func(r):
			if not r.ok:
				_fail(r.get("error", "Host registration failed"))
			else:
				_became_ready())
	else:
		home_planning = HomePlanningService.new(int(manifest.seed), profile, int(config.get("generation_workers", 1)))
		_became_ready()

func _became_ready():
	serving = true
	print("CLUSTER_READY ", config.role, " ", config.get("id", "gateway"), " ", config.port)

func _fail(message: String):
	push_error(message)
	get_tree().quit(1)

func _id() -> String:
	next_id += 1
	return boot + ":" + str(next_id)

func _db(request: Dictionary, callback: Callable):
	var id = _id()
	request.request_id = id
	request.world = config.get("world", "ocean")
	callbacks[id] = {"callback": callback, "deadline": Time.get_ticks_msec() + 45000}
	if not kernel.submit(JSON.stringify(DataChecks.native_value(request))):
		callbacks.erase(id)
		callback.call({"ok": false, "retryable": true, "error": "Server is busy; retry"})

func _complete(id: String, result: Dictionary):
	if callbacks.has(id):
		var callback: Callable = callbacks[id].callback
		callbacks.erase(id)
		callback.call(result)

func _process(_delta: float):
	if not kernel:
		return
	for raw in kernel.poll():
		var result: Variant = JSON.parse_string(raw)
		if result is Dictionary:
			_complete(result.get("request_id", ""), result)
	if terrain:
		terrain.poll()
	if domain_planning:
		domain_planning.poll()
	if home_planning:
		home_planning.poll()
	while listener.is_connection_available():
		var socket = listener.take_connection()
		if peers.size() >= MAX_PEERS:
			socket.disconnect_from_host()
		else:
			var connection = FrameConnection.new(socket)
			if tls_options:
				connection.use_tls(tls_options, true)
			_add_peer(connection)
	for id in peers.keys():
		if not peers.has(id):
			continue
		var p: Dictionary = peers[id]
		for message in p.wire.poll():
			_receive(p, message)
		if p.wire.closed or p.kind == "pending" and Time.get_ticks_msec() - p.created > 10000:
			p.wire.close()
			peers.erase(id)
			if p.has("link_key"):
				links.erase(p.link_key)
			for request_id in callbacks.keys():
				if callbacks.get(request_id, {}).get("link", "") == id:
					_complete(request_id, {"ok": false, "retryable": true, "error": "Simulation link disconnected; retry"})
	var now = Time.get_ticks_msec()
	for id in callbacks.keys():
		if callbacks[id].deadline < now:
			_complete(id, {"ok": false, "retryable": true, "error": "Server request timed out; retry"})
	if not serving:
		return
	if config.role == "host":
		if now >= _heartbeat_at:
			_heartbeat_at = now + 2000
			_db({"op": "heartbeat", "host": config.id, "boot": boot}, func(r):
				if not r.ok:
					# Stop accepting work immediately; SQL fences any outstanding write.
					serving = false
					_fail(r.get("error", "Host lease lost")))
		if now >= _outbox_at and not _outbox_busy:
			_outbox_at = now + 300
			_poll_outbox()
	else:
		if now >= _recovery_at and not _recovering:
			_recovery_at = now + 2000
			_recover_transfers()
		if now >= _versions_at and not _versions_busy:
			_versions_at = now + 500
			_poll_versions()
		if now >= _maintenance_at:
			_maintenance_at = now + 5000
			_db({"op": "prune_outbox"}, func(_r): pass)

func _add_peer(wire: FrameConnection, kind: String = "pending") -> Dictionary:
	var p = {"id": _id(), "wire": wire, "kind": kind, "created": Time.get_ticks_msec(), "player": "", "subscriptions": {}, "inflight": 0,
		"rate_at": Time.get_ticks_msec(), "rate_count": 0}
	peers[p.id] = p
	return p

func _link(endpoint: Dictionary, key: String) -> Dictionary:
	if links.has(key) and not links[key].wire.closed:
		return links[key]
	var wire = FrameConnection.new()
	if peers.size() >= MAX_PEERS:
		wire.close("Connection budget exceeded")
		return {"wire": wire, "id": ""}
	if endpoint.get("tls", false):
		wire.use_tls(TLSOptions.client(trusted_chain), false, endpoint.get("tls_name", endpoint.address))
	elif endpoint.address not in ["127.0.0.1", "::1", "localhost"]:
		wire.close("Remote cluster links require TLS")
	wire.connect_to(endpoint.address, int(endpoint.port))
	var p = _add_peer(wire, "internal_out")
	p.link_key = key
	links[key] = p
	wire.send({"type": "internal", "secret": config.secret})
	return p

func _rpc(endpoint: Dictionary, key: String, request: Dictionary, callback: Callable):
	var p = _link(endpoint, key)
	var id = _id()
	callbacks[id] = {"callback": callback, "deadline": Time.get_ticks_msec() + 45000, "link": p.id}
	if not p.wire.send({"type": "rpc", "id": id, "request": request}):
		_complete(id, {"ok": false, "retryable": true, "error": "Simulation host unavailable"})

func _same_secret(value: Variant) -> bool:
	if not value is String or value.length() != config.secret.length():
		return false
	var difference = 0
	var a = value.to_utf8_buffer()
	var b = config.secret.to_utf8_buffer()
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		difference |= a[i] ^ b[i]
	return difference == 0

func _receive(p: Dictionary, message: Dictionary):
	if not message.get("type") is String:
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
		if not serving:
			p.wire.close("Server starting")
			return
		if message.type in ["internal", "admin"] and _same_secret(message.get("secret")):
			p.kind = message.type
			p.wire.send({"type": "authenticated"})
		elif config.role == "control" and message.type == "hello" and message.get("protocol") == PROTOCOL and message.get("credential") is String and message.credential.length() == 64 and message.credential.is_valid_hex_number(false):
			p.kind = "joining"
			p.player = message.credential.sha256_text()
			_claim_peer(p)
		else:
			p.wire.close("Authentication failed")
		return
	if message.type == "authenticated" and p.kind == "internal_out":
		return
	if message.type == "reply" and p.kind in ["internal", "internal_out"] and message.get("id") is String:
		_complete(message.id, message)
		return
	if p.kind == "internal" and message.type == "rpc" and message.get("id") is String and message.get("request") is Dictionary:
		if config.role == "host":
			_host_request(message.request, func(r):
				r.type = "reply"
				r.id = message.id
				p.wire.send(r))
		else:
			var request: Dictionary = message.request
			if request.get("action") == "events" and request.get("records") is Array and request.records.size() <= 64:
				for record in request.records:
					_broadcast(record)
				p.wire.send({"type": "reply", "id": message.id, "ok": true})
		return
	if config.role != "control":
		p.wire.close("Only the gateway accepts players")
		return
	if p.kind == "admin" and message.type == "admin":
		_admin_request(p, message)
	elif p.kind == "client":
		_client_request(p, message)
	else:
		p.wire.close("Unexpected message")

func _claim_peer(p: Dictionary, page: int = 0, attempt: int = 0):
	if p.wire.closed:
		return
	home_planning.request(page, func(candidates):
		if p.wire.closed:
			return
		if candidates == null:
			p.wire.send({"type": "rejected", "error": "Home planning is busy; reconnect to retry"})
			return
		_db({"op": "claim", "player": p.player, "page": page, "candidates": candidates}, func(r):
			if r.ok and r.value.has("next_page") and attempt < 16:
				_claim_peer(p, int(r.value.next_page), attempt + 1)
			elif r.ok and r.value.has("island"):
				p.kind = "client"
				p.wire.send({"type": "welcome", "manifest": manifest, "home": r.value, "player": p.player})
			else:
				p.wire.send({"type": "rejected", "error": r.get("error", "Home planning is busy; reconnect to retry")})))

func _route(domain: String, request: Dictionary, callback: Callable, attempt: int = 0):
	_db({"op": "ensure", "domain": domain}, func(placement):
		if not placement.ok:
			callback.call(placement)
			return
		var d: Dictionary = placement.value
		var routed = request.duplicate(true)
		routed.domain = domain
		routed.epoch = d.epoch
		_rpc(d.endpoint, str(d.host) + ":" + str(d.boot), routed, func(r):
			if not r.get("ok", false) and attempt < 2 and "fenced" in r.get("error", ""):
				_route(domain, request, callback, attempt + 1)
			else:
				callback.call(r)))

func _valid_coords(value: Variant) -> bool:
	var limit = WorldTypes.OCEAN_COORD_LIMIT / 32 - 1
	return DataChecks.pair(value, -limit, limit, true)

func _result(p: Dictionary, id: Variant, result: Dictionary):
	var response = result.duplicate()
	response.erase("request_id")
	response.erase("op")
	response.type = "result"
	response.id = str(id)
	p.wire.send(response)

func _client_request(p: Dictionary, message: Dictionary):
	var requested_position: Variant = message.get("command", {}).get("position") if message.get("command") is Dictionary else null
	var requested_coords: Variant = message.get("coords") if message.type == "chunk" else null
	if _valid_coords(requested_coords):
		if _prepare_geography(p, Vector2i(requested_coords[0], requested_coords[1]), func(): _client_request(p, message), func(r): _result(p, message.get("id", ""), r)):
			return
	elif message.type == "command" and DataChecks.pair(requested_position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		if _prepare_geography(p, WorldData.chunk_at(Vector2i(requested_position[0], requested_position[1])), func(): _client_request(p, message), func(r): _result(p, message.get("id", ""), r)):
			return
	if message.type == "ping":
		p.wire.send({"type": "pong"})
	elif message.type == "unsubscribe" and message.get("chunks") is Array and message.chunks.size() <= MAX_SUBSCRIPTIONS:
		for coords in message.chunks:
			if _valid_coords(coords):
				p.subscriptions.erase("%d:%d" % [coords[0], coords[1]])
	elif message.type == "chunk" and _valid_coords(message.get("coords")):
		var coords = Vector2i(message.coords[0], message.coords[1])
		var key = "%d:%d" % [coords.x, coords.y]
		if p.inflight >= 24 or p.subscriptions.size() >= MAX_SUBSCRIPTIONS and not p.subscriptions.has(key):
			_result(p, message.get("id", key), {"ok": false, "error": "Subscription budget exceeded"})
			return
		var domain = atlas.domain_for_chunk(coords)
		p.subscriptions[key] = domain
		p.inflight += 1
		_route(domain, {"action": "chunk", "coords": [coords.x, coords.y]}, func(r):
			p.inflight -= 1
			if p.subscriptions.get(key) != domain:
				return
			if r.get("ok", false):
				p.wire.send({"type": "chunk", "coords": [coords.x, coords.y], "domain": domain, "epoch": r.value.epoch, "version": r.value.version, "chunk": r.value.chunk})
			else:
				_result(p, message.get("id", key), r))
	elif message.type == "command" and message.get("id") is String and message.id.length() >= 1 and message.id.length() <= 128 and message.get("command") is Dictionary:
		var command: Dictionary = message.command
		if p.inflight >= 24 or command.size() != 3 or command.get("type") != "place_tile" or not DataChecks.pair(command.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true) or not DataChecks.integer(command.get("tile"), 0, ContentCatalog.built_in().count() - 1):
			_result(p, message.id, {"ok": false, "error": "Invalid construction command or server busy"})
			return
		command = {"type": "place_tile", "position": [int(command.position[0]), int(command.position[1])], "tile": int(command.tile)}
		var cell = Vector2i(command.position[0], command.position[1])
		var domain = atlas.domain_for_chunk(WorldData.chunk_at(cell))
		p.inflight += 1
		_route(domain, {"action": "command", "command": command, "command_id": message.id, "player": p.player}, func(r):
			p.inflight -= 1
			if r.get("ok", false) and r.get("value") is Dictionary:
				r.value = r.value.get("result", {})
			_result(p, message.id, r))
	else:
		_result(p, message.get("id", ""), {"ok": false, "error": "Unknown or invalid request"})

func _host_request(request: Dictionary, callback: Callable):
	if request.get("action") == "metrics":
		_db({"op": "metrics"}, callback)
		return
	if not serving or not request.get("domain") is String or not DataChecks.integer(request.get("epoch"), 1, 9007199254740991):
		callback.call({"ok": false, "error": "Host unavailable or invalid ownership"})
		return
	var action = request.get("action", "")
	var requested_position: Variant = request.get("command", {}).get("position") if request.get("command") is Dictionary else null
	var requested_coords: Variant = request.get("coords")
	var planning_cell: Variant = Vector2i(requested_coords[0], requested_coords[1]) if action == "chunk" and _valid_coords(requested_coords) else null
	if action == "command" and DataChecks.pair(requested_position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		planning_cell = WorldData.chunk_at(Vector2i(requested_position[0], requested_position[1]))
	if planning_cell != null and domain_planning.prepare(planning_cell, func(ok):
		if ok:
			_host_request(request, callback)
		else:
			callback.call({"ok": false, "retryable": true, "error": "Domain planning is busy; retry"})):
		return
	if action == "chunk":
		if not _valid_coords(request.get("coords")):
			callback.call({"ok": false, "error": "Invalid chunk"})
			return
		var coords = Vector2i(request.coords[0], request.coords[1])
		if atlas.domain_for_chunk(coords) != request.domain:
			callback.call({"ok": false, "error": "Chunk belongs to a different domain"})
			return
		terrain.request(coords, func(chunk):
			if chunk == null:
				callback.call({"ok": false, "error": "Terrain generation is busy"})
				return
			_db({"op": "actor", "action": "snapshot", "domain": request.domain, "epoch": request.epoch}, func(r):
				if r.ok:
					var state: Dictionary = r.value.state
					r.value = {"chunk": ChunkCodec.encode(ChunkCodec.copy_with_edits(chunk, coords, state.edits)), "epoch": r.value.epoch, "version": r.value.version}
				callback.call(r)))
	elif action == "command":
		var command: Dictionary = request.get("command", {})
		if not DataChecks.pair(command.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
			callback.call({"ok": false, "error": "Invalid command position"})
			return
		var cell = Vector2i(command.position[0], command.position[1])
		var coords = WorldData.chunk_at(cell)
		if atlas.domain_for_chunk(coords) != request.domain:
			callback.call({"ok": false, "error": "Command belongs to a different domain"})
			return
		terrain.request(coords, func(chunk):
			if chunk == null:
				callback.call({"ok": false, "error": "Terrain generation is busy"})
				return
			var native_request = request.duplicate(true)
			native_request.op = "actor"
			native_request.ground = chunk.get_cell(cell - coords * 32, 0)
			_db(native_request, callback))
	elif action in ["snapshot", "transfer"]:
		var native_request = request.duplicate(true)
		native_request.op = "actor"
		_db(native_request, callback)
	else:
		callback.call({"ok": false, "error": "Unknown host action"})

func _admin_request(p: Dictionary, message: Dictionary):
	var op = message.get("op", "")
	var id = message.get("id", "")
	var position: Variant = message.get("position")
	if op in ["spawn_entity", "transfer_entity"] and DataChecks.pair(position, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
		if _prepare_geography(p, WorldData.chunk_at(Vector2i(position[0], position[1])), func(): _admin_request(p, message), func(r): _result(p, id, r)):
			return
	match op:
		"metrics":
			_db({"op": "status"}, func(r):
				if not r.ok:
					_result(p, id, r)
					return
				var hosts: Array = r.value.hosts.filter(func(h): return h.live)
				var metrics = {"remaining": hosts.size(), "results": {}}
				if hosts.is_empty():
					_result(p, id, {"ok": true, "value": {}})
				for host in hosts:
					_rpc(host.endpoint, str(host.id) + ":" + str(host.boot), {"action": "metrics"}, func(done):
						metrics.results[host.id] = done.get("value", {"error": done.get("error", "unavailable")})
						metrics.remaining -= 1
						if metrics.remaining == 0:
							_result(p, id, {"ok": true, "value": metrics.results})))
		"status":
			_db({"op": "status"}, func(r): _result(p, id, r))
		"ensure", "migrate":
			if not message.get("domain") is String or message.domain.length() > 128:
				_result(p, id, {"ok": false, "error": "Domain required"})
				return
			var request = {"op": op, "domain": message.domain, "admin": true}
			if message.has("destination_host"):
				request.destination_host = message.destination_host
			_db(request, func(r):
				if r.ok and op == "migrate":
					_broadcast({"domain": message.domain, "version": r.value.version, "epoch": r.value.epoch, "payload": {"kind": "resync"}})
				_result(p, id, r))
		"snapshot":
			_route(str(message.get("domain", "")), {"action": "snapshot"}, func(r): _result(p, id, r))
		"spawn_entity":
			if not DataChecks.pair(message.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
				_result(p, id, {"ok": false, "error": "Position required"})
				return
			var cell = Vector2i(message.position[0], message.position[1])
			var domain = atlas.domain_for_chunk(WorldData.chunk_at(cell))
			_route(domain, {"action": "command", "admin": true, "player": "administrator", "command_id": str(id), "command": {"type": "spawn_entity", "id": message.get("entity", ""), "position": [cell.x, cell.y], "inventory": _inventory(message.get("inventory", {}))}}, func(r): _result(p, id, r))
		"transfer_entity":
			if not DataChecks.pair(message.get("position"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true) or not message.get("source") is String:
				_result(p, id, {"ok": false, "error": "Source and destination position required"})
				return
			var destination = atlas.domain_for_chunk(WorldData.chunk_at(Vector2i(message.position[0], message.position[1])))
			_db({"op": "ensure", "domain": destination}, func(placement):
				if not placement.ok:
					_result(p, id, placement)
					return
				_route(message.source, {"action": "transfer", "admin": true, "transfer_id": str(id), "entity": message.get("entity", ""), "destination": destination, "position": [int(message.position[0]), int(message.position[1])], "prepare_only": message.get("prepare_only", false)}, func(r): _result(p, id, r)))
		_:
			_result(p, id, {"ok": false, "error": "Unknown administration operation"})

func _broadcast(record: Dictionary):
	for p in peers.values():
		if p.kind == "client" and record.domain in p.subscriptions.values():
			p.wire.send({"type": "event", "domain": record.domain, "version": record.version, "epoch": record.epoch, "payload": record.payload})

func _poll_outbox():
	_outbox_busy = true
	_db({"op": "outbox", "host": config.id, "boot": boot}, func(r):
		if not r.ok or r.value.is_empty():
			_outbox_busy = false
			return
		var records: Array = r.value
		_rpc(config.control, "control", {"action": "events", "records": records}, func(delivered):
			_outbox_busy = false
			if delivered.get("ok", false):
				for record in records:
					_db({"op": "ack", "id": int(record.id)}, func(_r): pass)))

func _recover_transfers():
	_recovering = true
	_db({"op": "pending_transfers"}, func(r):
		_recovering = false
		if not r.ok:
			return
		for transfer in r.value:
			_db({"op": "ensure", "domain": transfer.source}, func(source):
				if source.ok:
					_db({"op": "ensure", "domain": transfer.destination}, func(destination):
						if destination.ok:
							_db({"op": "finish_transfer", "transfer_id": transfer.id}, func(_done): pass))))

func _exit_tree():
	listener.stop()
	for p in peers.values():
		p.wire.close()
	if terrain:
		terrain.shutdown()
	if domain_planning:
		domain_planning.shutdown()
	if home_planning:
		home_planning.shutdown()
	if kernel:
		kernel.stop()

func _prepare_geography(p: Dictionary, coords: Vector2i, ready: Callable, failed: Callable) -> bool:
	if p.get("planning", 0) >= 24:
		failed.call({"ok": false, "retryable": true, "error": "Domain planning budget exceeded"})
		return true
	p.planning = p.get("planning", 0) + 1
	var deferred = domain_planning.prepare(coords, func(ok):
		p.planning -= 1
		if p.wire.closed:
			return
		if ok:
			ready.call()
		else:
			failed.call({"ok": false, "retryable": true, "error": "Domain planning is busy; retry"}))
	if not deferred:
		p.planning -= 1
	return deferred

func _inventory(value: Variant) -> Dictionary:
	if not value is Dictionary or value.size() > 256:
		return {"invalid": -1}
	var result = {}
	for key in value:
		if not DataChecks.integer(value[key], 0, 1000000000):
			return {"invalid": -1}
		result[key] = int(value[key])
	return result

func _poll_versions():
	var subscribed = {}
	for p in peers.values():
		if p.kind == "client":
			for domain in p.subscriptions.values():
				subscribed[domain] = true
	for domain in _known_versions.keys():
		if not subscribed.has(domain):
			_known_versions.erase(domain)
	if subscribed.is_empty():
		return
	_versions_busy = true
	var domains: Array = subscribed.keys()
	var progress = {"remaining": ceili(float(domains.size()) / 4096.0)}
	# Batch queries keep the gateway's database work bounded per frame.
	for offset in range(0, domains.size(), 4096):
		_db({"op": "domain_versions", "domains": domains.slice(offset, offset + 4096)}, func(r):
			progress.remaining -= 1
			_versions_busy = progress.remaining > 0
			if not r.ok:
				return
			for d in r.value:
				var pair = [d.epoch, d.version]
				if _known_versions.get(d.id) != pair:
					_known_versions[d.id] = pair
					_broadcast({"domain": d.id, "epoch": d.epoch, "version": d.version, "payload": {"kind": "resync"}}))
