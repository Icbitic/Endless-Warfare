class_name ServerMaintenance
extends RefCounted

# The server owns this service; a weak reference prevents lifetime cycles.
var _server: WeakRef
var s: Node:
	get: return _server.get_ref()
var _heartbeat_at = 0
var _outbox_at = 0
var _recovery_at = 0
var _outbox_busy = false
var _recovering = false
var _versions_at = 0
var _versions_busy = false
var _maintenance_at = 0
var _known_versions: Dictionary = {}
var _activity_at = 0
var _activity_busy = false
var _activity_cursor = ""

func _init(server: Node):
	_server = weakref(server)

func poll_outbox():
	_outbox_busy = true
	s.requests.db({"op": "outbox", "host": s.config.id, "boot": s.boot}, func(r):
		if not r.ok or r.value.is_empty():
			_outbox_busy = false
			return
		var records: Array = r.value
		s.transport.rpc(s.config.control, "control", {"action": "events", "records": records}, func(delivered):
			_outbox_busy = false
			if delivered.get("ok", false):
				for record in records:
					s.requests.db({"op": "ack", "id": int(record.id)}, func(_r): pass)))

func recover_transfers():
	_recovering = true
	s.requests.db({"op": "pending_transfers"}, func(r):
		_recovering = false
		if not r.ok:
			return
		for transfer in r.value:
			s.requests.db({"op": "ensure", "domain": transfer.source}, func(source):
				if source.ok:
					s.requests.db({"op": "ensure", "domain": transfer.destination}, func(destination):
						if destination.ok:
							s.requests.db({"op": "finish_transfer", "transfer_id": transfer.id}, func(_done): pass))))

func poll_versions():
	var subscribed = {}
	for p in s.transport.peers.values():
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
	var progress = {"remaining": ceili(float(domains.size()) / 512.0)}
	# Batch queries keep the gateway's database work bounded per frame.
	for offset in range(0, domains.size(), 512):
		s.requests.db({"op": "domain_versions", "domains": domains.slice(offset, offset + 512)}, func(r):
			progress.remaining -= 1
			_versions_busy = progress.remaining > 0
			if not r.ok:
				return
			for d in r.value:
				var pair = [d.epoch, d.version]
				if _known_versions.get(d.id) != pair:
					_known_versions[d.id] = pair
					s.gateway.broadcast({"domain": d.id, "epoch": d.epoch, "version": d.version, "payload": {"kind": "resync"}}))

func poll():
	var now = Time.get_ticks_msec()
	if not s.serving:
		return
	if s.config.role == "host":
		if now >= _heartbeat_at:
			_heartbeat_at = now + 2000
			s.requests.db({"op": "heartbeat", "host": s.config.id, "boot": s.boot}, func(r):
				if not r.ok:
					# Stop accepting work immediately; SQL fences any outstanding write.
					s.serving = false
					s._fail(r.get("error", "Host lease lost")))
		if now >= _activity_at and not _activity_busy:
			poll_activity()
		if now >= _outbox_at and not _outbox_busy:
			_outbox_at = now + 300
			poll_outbox()
	else:
		if now >= _activity_at and not _activity_busy:
			poll_activity()
		if now >= _recovery_at and not _recovering:
			_recovery_at = now + 2000
			recover_transfers()
		if now >= _versions_at and not _versions_busy:
			_versions_at = now + 500
			poll_versions()
		if now >= _maintenance_at:
			_maintenance_at = now + 5000
			s.requests.db({"op": "prune_outbox"}, func(_r): pass)

func poll_activity() -> void:
	_activity_busy = true
	_activity_at = Time.get_ticks_msec()+1000
	var hosting = s.config.role == "host"
	var query = {"op":"active_domains" if hosting else "orphaned_activity","cursor":_activity_cursor}
	if hosting:
		query.host = s.config.id
		query.boot = s.boot
	s.requests.db(query,func(response):
		_activity_busy = false
		if not response.ok: return
		_activity_cursor = response.value.get("next_cursor","")
		_activity_at = Time.get_ticks_msec()+(200 if not _activity_cursor.is_empty() else 1000)
		for domain: Dictionary in response.value.domains:
			if hosting:
				s.requests.db({"op":"actor","action":"wake","domain":domain.id,"epoch":domain.epoch,"version":domain.version},func(_done): pass)
			else:
				s.requests.db({"op":"ensure","domain":domain.id},func(_done): pass))
