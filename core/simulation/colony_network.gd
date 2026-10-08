class_name ColonyNetwork
extends Node

# Cooperative, host-authoritative ENet. All RPCs share the reliable ordered channel.
signal connection_status(message: String)
const PROTOCOL = 8
const MAX_PEERS = 8
const COMMANDS_PER_SECOND = 30
var session
var _outgoing: Dictionary = {}
var _incoming: Dictionary = {}
var _buffered_cells: Array = []
var _buffered_state: Dictionary = {}
var _dirty_state: Dictionary = {}
var last_rejection: String = ""
var _limits: Dictionary = {}
var _approved_peers: Dictionary = {}
var _sequences: Dictionary = {}
var _replication_time: float = 0.0
var ready_for_commands: bool = false
var _bound_world: WorldData

func _ready():
	multiplayer.peer_connected.connect(_peer_connected)
	multiplayer.peer_disconnected.connect(_peer_disconnected)
	multiplayer.connected_to_server.connect(_connected)
	multiplayer.connection_failed.connect(_connection_failed)
	multiplayer.server_disconnected.connect(_server_disconnected)
	session.world_replaced.connect(_bind_world)
	session.command_finished.connect(_command_finished)

func host(port: int = 24567) -> Error:
	if session.world == null or port < 1024 or port > 65535:
		return ERR_INVALID_PARAMETER
	disconnect_game()
	last_rejection = ""
	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_server(port, MAX_PEERS)
	if error == OK:
		multiplayer.multiplayer_peer = peer
		ready_for_commands = true
		connection_status.emit("Hosting co-op on port " + str(port))
	return error

func join_game(address: String, port: int = 24567) -> Error:
	if session.is_generating():
		return ERR_BUSY
	if address.is_empty() or port < 1024 or port > 65535:
		return ERR_INVALID_PARAMETER
	disconnect_game()
	last_rejection = ""
	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_client(address, port)
	if error == OK:
		multiplayer.multiplayer_peer = peer
		connection_status.emit("Connecting...")
	return error

func disconnect_game():
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_outgoing.clear()
	_incoming.clear()
	_buffered_cells.clear()
	_buffered_state.clear()
	_dirty_state.clear()
	_limits.clear()
	_approved_peers.clear()
	_sequences.clear()
	session.peer_players.clear()
	ready_for_commands = false

func send_command(command: Dictionary, sequence: int) -> Error:
	if not ready_for_commands or not multiplayer.has_multiplayer_peer():
		return ERR_UNAVAILABLE
	_receive_command.rpc_id(1, command, sequence)
	return OK

func _bind_world(world: WorldData):
	if _bound_world and _bound_world.cells_changed.is_connected(_world_changed):
		_bound_world.cells_changed.disconnect(_world_changed)
		_bound_world.edits_changed.disconnect(_edits_changed)
		_bound_world.mod_state.changed.disconnect(_state_changed)
		_bound_world.claims.changed.disconnect(_claims_changed)
	_bound_world = world
	_bound_world.cells_changed.connect(_world_changed)
	_bound_world.edits_changed.connect(_edits_changed)
	_bound_world.mod_state.changed.connect(_state_changed)
	_bound_world.claims.changed.connect(_claims_changed)
	_dirty_state.clear()
	if session.is_authority() and multiplayer.has_multiplayer_peer():
		for peer in _approved_peers:
			if world.is_ocean():
				session.assign_home(session.peer_players[peer])
			_start_snapshot(peer)

func _peer_connected(peer: int):
	# Wait for the client's protocol hello before sending state.
	connection_status.emit("Peer connected: " + str(peer))

func _peer_disconnected(peer: int):
	_outgoing.erase(peer)
	_limits.erase(peer)
	_approved_peers.erase(peer)
	_sequences.erase(peer)
	session.peer_players.erase(peer)

func _connected():
	_hello.rpc_id(1, PROTOCOL, session.content.fingerprint(), session.content.profile(), session.local_player_token)

func _connection_failed():
	disconnect_game()
	connection_status.emit("Connection failed")

func _server_disconnected():
	# Keep the last authoritative snapshot for local play; no automatic host migration.
	disconnect_game()
	connection_status.emit(last_rejection if not last_rejection.is_empty() else "Host disconnected; retained local snapshot")

@rpc("any_peer", "call_remote", "reliable")
func _hello(protocol: int, fingerprint: String, mods: Array, credential: String):
	if not multiplayer.is_server():
		return
	var peer = multiplayer.get_remote_sender_id()
	if protocol != PROTOCOL or session.world == null:
		_reject_peer(peer, "Incompatible network protocol or host world unavailable")
		return
	if fingerprint != session.content.fingerprint() or mods != session.content.profile():
		_reject_peer(peer, "Mod mismatch: use the host's mod versions, files and load order")
		return
	if _approved_peers.has(peer):
		return
	if credential.length() != 64 or not credential.is_valid_hex_number(false):
		_reject_peer(peer, "Invalid player identity")
		return
	var player = credential.sha256_text()
	if player == session.local_player_id() or player in session.peer_players.values():
		_reject_peer(peer, "This player is already connected")
		return
	if session.world.is_ocean():
		var error = session.assign_home(player)
		if error != OK:
			_reject_peer(peer, "Unable to assign a home island")
			return
	session.peer_players[peer] = player
	_approved_peers[peer] = true
	_start_snapshot(peer)

func _reject_peer(peer: int, reason: String) -> void:
	_rejected.rpc_id(peer, reason)
	# Give the reliable rejection packet time to arrive before closing ENet.
	get_tree().create_timer(0.2).timeout.connect(func():
		if multiplayer.is_server() and multiplayer.get_peers().has(peer):
			multiplayer.multiplayer_peer.disconnect_peer(peer))

@rpc("authority", "call_remote", "reliable")
func _rejected(reason: String) -> void:
	last_rejection = reason
	disconnect_game()
	connection_status.emit(reason)

func _start_snapshot(peer: int):
	session.mod_runtime.synchronize()
	var document = SaveService.encode(session.world, {}, session.tick, session.paused)
	var states = []
	for scope in ["systems", "things"]:
		for key in document.mod_state[scope]:
			states.append([scope, key, document.mod_state[scope][key]])
	_outgoing[peer] = {"chunks": document.world.chunks, "index": 0, "states": states, "state_index": 0, "edits": document.world.get("edits", []), "edit_index": 0}
	document.world.chunks = []
	if document.world.has("edits"):
		document.world.edits = []
	document.mod_state = {"systems": {}, "things": {}}
	_begin_snapshot.rpc_id(peer, PROTOCOL, document)

@rpc("authority", "call_remote", "reliable")
func _begin_snapshot(protocol: int, document: Dictionary):
	if protocol != PROTOCOL or not document.get("world") is Dictionary or not SaveService.integer(document.world.get("size"), 0, WorldTypes.MAX_WORLD_SIZE) or document.get("mods") != session.content.profile():
		_connection_failed()
		return
	ready_for_commands = false
	_incoming = document
	_buffered_cells.clear()
	_buffered_state.clear()
	connection_status.emit("Receiving world snapshot...")

@rpc("authority", "call_remote", "reliable")
func _snapshot_chunk(record: Dictionary):
	if not _incoming.is_empty():
		_incoming.world.chunks.append(record)

@rpc("authority", "call_remote", "reliable")
func _snapshot_edits(records: Array) -> void:
	if not _incoming.is_empty() and _incoming.world.has("edits"):
		_incoming.world.edits.append_array(records)

@rpc("authority", "call_remote", "reliable")
func _snapshot_state(records: Array) -> void:
	if _incoming.is_empty():
		return
	for record in records:
		_incoming.mod_state[record[0]][record[1]] = record[2]

@rpc("authority", "call_remote", "reliable")
func _finish_snapshot():
	if _incoming.is_empty():
		return
	var decoded = SaveService.decode(_incoming, session.content)
	if decoded.error != OK:
		_connection_failed()
		return
	var paused = _incoming.paused
	_incoming.clear()
	session.replace_world(decoded.world, decoded.tick, true, paused)
	_apply_cells(_buffered_cells)
	_buffered_cells.clear()
	_apply_state(_buffered_state.values())
	_buffered_state.clear()
	ready_for_commands = true
	connection_status.emit("Connected; world synchronized")

@rpc("any_peer", "call_remote", "reliable")
func _receive_command(command: Dictionary, sequence: int):
	if not multiplayer.is_server():
		return
	var peer = multiplayer.get_remote_sender_id()
	if peer <= 1 or not _approved_peers.has(peer) or _outgoing.has(peer):
		return
	var now = Time.get_ticks_msec()
	var window = _limits.get(peer, {"start": now, "count": 0})
	if now - window.start >= 1000:
		window = {"start": now, "count": 0}
	window.count += 1
	_limits[peer] = window
	if window.count > COMMANDS_PER_SECOND or sequence <= _sequences.get(peer, -1):
		return
	_sequences[peer] = sequence
	session.enqueue_command(command, peer, sequence)

func _command_finished(actor: int, sequence: int, error: int):
	if session.is_authority() and actor != 1 and multiplayer.get_peers().has(actor):
		_command_result.rpc_id(actor, sequence, error)

@rpc("authority", "call_remote", "reliable")
func _command_result(sequence: int, error: int):
	session.command_finished.emit(multiplayer.get_unique_id(), sequence, error)

func _world_changed(positions: Array[Vector2i]):
	if session.world.is_procedural() or not session.is_authority() or multiplayer.get_peers().is_empty():
		return
	var records = []
	for pos in positions:
		for layer in range(6):
			records.append([pos.x, pos.y, layer, session.world.get_cell(pos.x, pos.y, layer)])
	for peer in _approved_peers:
		_receive_cells.rpc_id(peer, records)

func _edits_changed(records: Array) -> void:
	if not session.is_authority():
		return
	for peer in _approved_peers:
		_receive_cells.rpc_id(peer, records)

func _state_changed(scope: String, key: String, value: Variant) -> void:
	if session.is_authority() and not _approved_peers.is_empty():
		_dirty_state[scope + "/" + key] = [scope, key, value]

func _claims_changed() -> void:
	if not session.is_authority() or not _bound_world.is_ocean():
		return
	for peer in _approved_peers:
		_receive_claims.rpc_id(peer, _bound_world.claims.snapshot())

@rpc("authority", "call_remote", "reliable")
func _receive_claims(records: Array) -> void:
	if not _incoming.is_empty():
		_incoming.world.claims = records
	elif ready_for_commands and session.world and session.world.is_ocean():
		session.world.claims.restore(records, session.world.world_seed, session.world.generation_info.profile.ocean_density, session.world.generation_info.profile.get("ocean_island_scale", 1.0), session.world.generation_info.profile.get("ocean_cluster_layout", 0))

@rpc("authority", "call_remote", "reliable")
func _receive_state(records: Array) -> void:
	if not _incoming.is_empty():
		for record in records:
			_buffered_state[record[0] + "/" + record[1]] = record
	elif ready_for_commands:
		_apply_state(records)

func _apply_state(records: Array) -> void:
	for record in records:
		if record is Array and record.size() == 3:
			session.world.mod_state.set_value(record[0], record[1], record[2])

@rpc("authority", "call_remote", "reliable")
func _receive_cells(records: Array):
	if not _incoming.is_empty():
		_buffered_cells.append_array(records)
	elif ready_for_commands:
		_apply_cells(records)

func _apply_cells(records: Array):
	if not session.world:
		return
	session.world.begin_batch()
	for record in records:
		session.world.set_cell(int(record[0]), int(record[1]), int(record[2]), int(record[3]))
	session.world.end_batch()

@rpc("authority", "call_remote", "reliable")
func _receive_clock(tick: int, paused: bool):
	if not _incoming.is_empty():
		_incoming.tick = tick
		_incoming.paused = paused
	session.tick = tick
	session.paused = paused

func _process(delta: float):
	if not session.is_authority():
		return
	# Two chunks per peer per frame bounds snapshot transmission work.
	for peer in _outgoing.keys():
		var state = _outgoing[peer]
		for _i in range(2):
			if state.index < state.chunks.size():
				_snapshot_chunk.rpc_id(peer, state.chunks[state.index])
				state.index += 1
		if state.index < state.chunks.size():
			continue
		if state.edit_index < state.edits.size():
			var end = mini(state.edit_index + 256, state.edits.size())
			_snapshot_edits.rpc_id(peer, state.edits.slice(state.edit_index, end))
			state.edit_index = end
			continue
		var records = []
		var bytes = 0
		while state.state_index < state.states.size() and records.size() < 32:
			var record: Array = state.states[state.state_index]
			var size = JSON.stringify(record).to_utf8_buffer().size()
			if not records.is_empty() and bytes + size > 256 * 1024:
				break
			records.append(record)
			bytes += size
			state.state_index += 1
		if not records.is_empty():
			_snapshot_state.rpc_id(peer, records)
		if state.state_index == state.states.size():
			_finish_snapshot.rpc_id(peer)
			_outgoing.erase(peer)
	_replication_time += delta
	if _replication_time < 0.1:
		return
	_replication_time = 0.0
	if not _approved_peers.is_empty():
		var records = []
		var bytes = 0
		for key in _dirty_state.keys():
			var record: Array = _dirty_state[key]
			var size = JSON.stringify(record).to_utf8_buffer().size()
			if records.size() >= 32 or (not records.is_empty() and bytes + size > 256 * 1024):
				break
			records.append(record)
			bytes += size
			_dirty_state.erase(key)
		for peer in _approved_peers:
			_receive_clock.rpc_id(peer, session.tick, session.paused)
			if not records.is_empty():
				_receive_state.rpc_id(peer, records)
