class_name TerrainStream
extends Node

# Disposable client working set; all authoritative terrain comes from a host.
const MAX_CHUNKS = 160
const MAX_INFLIGHT = 8
var world: WorldData
var network: ClientNetwork
var last_error: Error = OK
var desired: Array[Vector2i] = []
var pending: Dictionary = {}
var metadata: Dictionary = {}
var versions: Dictionary = {}
var epochs: Dictionary = {}
var _retry_at = 0

func bind_world(value: WorldData, connection: ClientNetwork):
	world = value
	network = connection
	desired.clear()
	pending.clear()
	metadata.clear()
	versions.clear()
	epochs.clear()
	last_error = OK

func request_view(area: Rect2i):
	if not world or not world.is_procedural():
		return
	area = world.clip_area(area.grow(32))
	var center = WorldData.chunk_at(area.get_center())
	var first = WorldData.chunk_at(area.position)
	var last = WorldData.chunk_at(area.end - Vector2i.ONE)
	var next: Array[Vector2i] = []
	# Bound enumeration as well as residency at extreme overview zooms.
	for y in range(maxi(first.y, center.y - 8), mini(last.y, center.y + 8) + 1):
		for x in range(maxi(first.x, center.x - 8), mini(last.x, center.x + 8) + 1):
			next.append(Vector2i(x, y))
	next.sort_custom(func(a, b): return (a - center).length_squared() < (b - center).length_squared())
	if next.size() > MAX_CHUNKS:
		next.resize(MAX_CHUNKS)
	desired = next
	var removed = []
	for coords in metadata.keys():
		if coords not in desired:
			world.unload_chunk(coords)
			metadata.erase(coords)
			removed.append([coords.x, coords.y])
	for coords in pending.keys():
		if coords not in desired:
			pending.erase(coords)
			removed.append([coords.x, coords.y])
	if not removed.is_empty():
		network.send({"type": "unsubscribe", "chunks": removed})
	var domains = {}
	for entry in metadata.values():
		domains[entry.domain] = true
	for domain in versions.keys():
		if not domains.has(domain):
			versions.erase(domain)
			epochs.erase(domain)

func _process(_delta: float):
	if not network or not network.ready_for_commands or not world:
		return
	var now = Time.get_ticks_msec()
	for coords in pending.keys():
		if now - pending[coords] > 45000:
			pending.erase(coords)
			last_error = ERR_TIMEOUT
	if now < _retry_at:
		return
	for coords in desired:
		if pending.size() >= MAX_INFLIGHT:
			break
		if pending.has(coords) or world.chunks.has(coords) and not metadata.get(coords, {}).get("stale", false):
			continue
		if network.send({"type": "chunk", "id": "chunk:%d:%d" % [coords.x, coords.y], "coords": [coords.x, coords.y]}):
			pending[coords] = now

func receive(message: Dictionary):
	if message.get("type") == "chunk":
		if not DataChecks.pair(message.get("coords"), -31249999, 31249999, true) or not message.get("domain") is String or not DataChecks.integer(message.get("version"), 0, 9007199254740991) or not DataChecks.integer(message.get("epoch"), 1, 9007199254740991):
			last_error = ERR_INVALID_DATA
			return
		var coords = Vector2i(message.coords[0], message.coords[1])
		pending.erase(coords)
		if coords not in desired:
			return
		var domain: String = message.domain
		if message.epoch < epochs.get(domain, 0) or message.version < versions.get(domain, 0):
			return
		var chunk = ChunkCodec.decode(message.get("chunk"))
		if chunk == null:
			last_error = ERR_INVALID_DATA
			return
		epochs[domain] = int(message.epoch)
		versions[domain] = int(message.version)
		metadata[coords] = {"domain": domain, "epoch": int(message.epoch), "version": int(message.version)}
		world.install_chunk(coords, chunk)
		last_error = OK
	elif message.get("type") == "event" and message.get("domain") is String:
		var domain: String = message.domain
		if message.get("epoch", 0) < epochs.get(domain, 0) or message.get("version", -1) < versions.get(domain, 0):
			return
		epochs[domain] = int(message.epoch)
		versions[domain] = int(message.version)
		# A complete chunk snapshot is the resynchronization unit. This also
		# closes snapshot/event races and handles migrations without delta gaps.
		for coords in metadata.keys():
			if metadata[coords].domain == domain and (metadata[coords].version < int(message.version) or metadata[coords].epoch < int(message.epoch)):
				metadata[coords].stale = true
				pending.erase(coords)
	elif message.get("type") == "result" and str(message.get("id", "")).begins_with("chunk:") and not message.get("ok", false):
		var pieces = str(message.id).split(":")
		if pieces.size() == 3:
			pending.erase(Vector2i(int(pieces[1]), int(pieces[2])))
		last_error = ERR_BUSY
		_retry_at = Time.get_ticks_msec() + 1000
