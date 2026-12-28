class_name TerrainStream
extends Node

# Disposable authoritative snapshots. Recent inactive chunks remain available
# for backtracking, but subscriptions and pending work follow only current demand.
const MAX_CHUNKS = 768
const MAX_DESIRED = 160
const MAX_INFLIGHT = 16
const TIMEOUT_MSEC = 45000
var world: WorldData
var network: ClientNetwork
var last_error: Error = OK
var desired: Array[Vector2i] = []
var pending: Dictionary[Vector2i, Dictionary] = {}
var metadata: Dictionary[Vector2i, Dictionary] = {}
var versions: Dictionary[String, int] = {}
var epochs: Dictionary[String, int] = {}
var completed = 0
var cancelled = 0
var _desired: Dictionary[Vector2i, bool] = {}
var _requests: Dictionary[String, Vector2i] = {}
var _retry: Dictionary[Vector2i, Dictionary] = {}
var _sequence = 0
var _clock = 0
var _credits = float(MAX_INFLIGHT)
var _credit_at = 0
var _interest_revision = -1
var _interest_id = 0

func bind_world(value: WorldData, connection: ClientNetwork) -> void:
	world = value
	network = connection
	desired.clear()
	_desired.clear()
	pending.clear()
	_requests.clear()
	_retry.clear()
	metadata.clear()
	versions.clear()
	epochs.clear()
	_interest_revision = -1
	_interest_id = 0
	last_error = OK

func request_view(interest: ChunkInterest) -> void:
	if not world or not world.is_procedural() or (_interest_id == interest.get_instance_id() and _interest_revision == interest.revision):
		return
	_interest_id = interest.get_instance_id()
	_interest_revision = interest.revision
	desired.assign(interest.terrain)
	_desired = interest.terrain_set.duplicate()
	_clock += 1
	var removed = []
	for coords in metadata:
		if _desired.has(coords):
			metadata[coords].used = _clock
		elif metadata[coords].get("subscribed", true):
			metadata[coords].subscribed = false
			metadata[coords].stale = true
			var wire = WorldGeography.canonical_chunk(coords)
			removed.append([wire.x, wire.y])
	for coords in pending.keys():
		if not _desired.has(coords):
			_drop_pending(coords)
			cancelled += 1
			var wire = WorldGeography.canonical_chunk(coords)
			removed.append([wire.x, wire.y])
	for coords in _retry.keys():
		if not _desired.has(coords):
			_retry.erase(coords)
	if not removed.is_empty():
		var retained = {}
		for coords in desired: retained[WorldGeography.canonical_chunk(coords)] = true
		var unique = {}
		for pair in removed:
			var wire = Vector2i(pair[0],pair[1])
			if not retained.has(wire): unique[wire] = pair
		if not unique.is_empty(): network.send({"type": "unsubscribe", "chunks": unique.values()})
	_evict()

func _process(_delta: float) -> void:
	if not network or not network.ready_for_commands or not world:
		return
	var now = Time.get_ticks_msec()
	_credits = minf(MAX_INFLIGHT, _credits + maxf(0, now - _credit_at) * 0.096)
	_credit_at = now
	for coords in pending.keys():
		if now - pending[coords].sent > TIMEOUT_MSEC:
			_drop_pending(coords)
			_retry_later(coords, now)
			last_error = ERR_TIMEOUT
	# Retained snapshots can render during subscription renewal. Missing data
	# and known authoritative edits must not queue behind cached revalidation.
	for revalidating in [false,true]:
		for coords in desired:
			if pending.size() >= MAX_INFLIGHT or _credits < 1.0:
				return
			if pending.has(coords) or metadata.has(coords) and not metadata[coords].get("stale", false):
				continue
			var retained = world.chunks.has(coords) and metadata.has(coords) and not metadata[coords].get("subscribed",true)
			if retained != revalidating: continue
			if now < _retry.get(coords, {}).get("at", 0):
				continue
			_sequence += 1
			var id = "chunk:%d" % _sequence
			var wire = WorldGeography.canonical_chunk(coords)
			if network.send({"type": "chunk", "id": id, "coords": [wire.x, wire.y]}):
				_credits -= 1.0
				pending[coords] = {"id": id, "sent": now}
				_requests[id] = coords

func receive(message: Dictionary) -> void:
	var kind = message.get("type")
	if kind == "chunk":
		var id = str(message.get("id", ""))
		if not _requests.has(id):
			return # Late replies never consume a newer request for the same chunk.
		var coords = _requests[id]
		if not GameProtocol.chunk_coords(message.get("coords")) or Vector2i(message.coords[0], message.coords[1]) != WorldGeography.canonical_chunk(coords) or not message.get("domain") is String or not DataChecks.integer(message.get("version"), 0, 9007199254740991) or not DataChecks.integer(message.get("epoch"), 1, 9007199254740991):
			_drop_pending(coords)
			_retry_later(coords, Time.get_ticks_msec())
			last_error = ERR_INVALID_DATA
			return
		_drop_pending(coords)
		if not _desired.has(coords):
			return
		var domain: String = message.domain
		if message.epoch < epochs.get(domain, 0) or message.version < versions.get(domain, 0):
			return
		var chunk = ChunkCodec.decode(message.get("chunk"))
		if chunk == null:
			_retry_later(coords, Time.get_ticks_msec())
			last_error = ERR_INVALID_DATA
			return
		epochs[domain] = int(message.epoch)
		versions[domain] = int(message.version)
		metadata[coords] = {"domain": domain, "epoch": int(message.epoch), "version": int(message.version), "used": _clock, "subscribed": true}
		_retry.erase(coords)
		if not chunk.same_data(world.chunks.get(coords)):
			world.install_chunk(coords, chunk)
		completed += 1
		last_error = OK
		_evict()
	elif kind == "event" and message.get("domain") is String:
		var domain: String = message.domain
		if not DataChecks.integer(message.get("epoch"), 1, 9007199254740991) or not DataChecks.integer(message.get("version"), 0, 9007199254740991):
			return
		if message.epoch < epochs.get(domain, 0) or message.version < versions.get(domain, 0):
			return
		epochs[domain] = int(message.epoch)
		versions[domain] = int(message.version)
		for coords in metadata:
			if metadata[coords].domain == domain and (metadata[coords].version < int(message.version) or metadata[coords].epoch < int(message.epoch)):
				metadata[coords].stale = true
				_drop_pending(coords)
	elif kind == "result" and not message.get("ok", false):
		var id = str(message.get("id", ""))
		if _requests.has(id):
			var coords = _requests[id]
			_drop_pending(coords)
			_retry_later(coords, Time.get_ticks_msec())
			last_error = ERR_BUSY

func _drop_pending(coords: Vector2i) -> void:
	if pending.has(coords):
		_requests.erase(pending[coords].id)
		pending.erase(coords)

func _retry_later(coords: Vector2i, now: int) -> void:
	var attempts = mini(4, _retry.get(coords, {}).get("attempts", 0) + 1)
	_retry[coords] = {"at": now + 125 * (1 << attempts), "attempts": attempts}

func _evict() -> void:
	while metadata.size() > MAX_CHUNKS:
		var oldest = Vector2i.ZERO
		var age = 9223372036854775807
		var found = false
		for coords in metadata:
			if not _desired.has(coords) and metadata[coords].used < age:
				oldest = coords
				age = metadata[coords].used
				found = true
		if not found:
			break
		metadata.erase(oldest)
		world.unload_chunk(oldest)
	var domains = {}
	for entry in metadata.values():
		domains[entry.domain] = true
	for domain in versions.keys():
		if not domains.has(domain):
			versions.erase(domain)
			epochs.erase(domain)

func stats() -> Dictionary:
	var oldest = 0
	for request in pending.values():
		oldest = maxi(oldest, Time.get_ticks_msec() - request.sent)
	return {"desired": desired.size(), "resident": metadata.size(), "pending": pending.size(), "oldest_msec": oldest, "completed": completed, "cancelled": cancelled}
