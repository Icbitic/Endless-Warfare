class_name GameSession
extends Node

signal world_replaced(world: WorldData)
signal command_finished(id: String, result: Dictionary)
signal status_changed(message: String)
var world: WorldData
var content = ContentCatalog.built_in()
var home: Dictionary = {}
var player = ""
var network: ClientNetwork
var terrain_stream: TerrainStream
var map_stream: MapSummaryStream
var local_player_token = ""
var _pending: Dictionary = {}
var _sequence = 0
var _command_prefix = Crypto.new().generate_random_bytes(16).hex_encode()

func _ready():
	network = ClientNetwork.new()
	add_child(network)
	map_stream = MapSummaryStream.new()
	add_child(map_stream)
	terrain_stream = TerrainStream.new()
	add_child(terrain_stream)
	network.message_received.connect(_receive)
	network.connection_status.connect(func(message): status_changed.emit(message))

func connect_to_server(address: String, port: int, secure: bool = false, ca_file: String = "") -> Error:
	_pending.clear()
	return network.join_game(address, port, local_player_token, secure, ca_file)

func request_command(command: Dictionary) -> Error:
	if not network.ready_for_commands or _pending.size() >= 128:
		return ERR_UNAVAILABLE
	if command.size() != 3 or command.get("type") != "place_tile" or not world.valid_position(command.get("position")) or not DataChecks.integer(command.get("tile"), 0, content.count() - 1):
		return ERR_INVALID_PARAMETER
	_sequence += 1
	if world.is_ocean():
		command = command.duplicate(true)
		var cell = WorldGeography.canonical(Vector2i(command.position[0],command.position[1]))
		command.position = [cell.x,cell.y]
	var id = _command_prefix + ":" + str(_sequence)
	_pending[id] = {"command": command.duplicate(true), "sent": 0}
	_send_command(id)
	return OK

func _send_command(id: String):
	if network.send({"type": "command", "id": id, "command": _pending[id].command}):
		_pending[id].sent = Time.get_ticks_msec()

func _process(_delta: float):
	if network and network.ready_for_commands:
		for id in _pending.keys():
			if Time.get_ticks_msec() - _pending[id].sent > 10000:
				_send_command(id)

func _receive(message: Dictionary):
	if message.get("type") == "welcome":
		var manifest: Variant = message.get("manifest")
		if not manifest is Dictionary or manifest.get("protocol") != GameProtocol.VERSION or manifest.get("architecture") != GameProtocol.ARCHITECTURE or manifest.get("generator") != TerrainGenerationProfile.VERSION or manifest.get("content") != content.fingerprint() or TerrainGenerationProfile.from_dictionary(manifest.get("profile")) == null or not message.get("home") is Dictionary or not DataChecks.pair(message.home.get("center"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
			network.disconnect_game()
			status_changed.emit("Server build differs from this client.")
			return
		home = message.home
		player = str(message.player)
		var incoming = WorldData.new(0, int(manifest.seed), content)
		if message.has("survey_keys") and not incoming.pages.set_survey_keys(message.survey_keys):
			network.disconnect_game()
			status_changed.emit("Server sent an invalid chart index.")
			return
		world = incoming
		world.pages.geography_id = str(message.get("geography",""))
		world.generation_info = {"version": manifest.generator, "profile": manifest.profile, "start": home.center, "streaming": true}
		terrain_stream.bind_world(world, network)
		map_stream.bind_world(world,network)
		world_replaced.emit(world)
		for id in _pending:
			_send_command(id)
	elif message.get("type") == "result" and _pending.has(str(message.get("id", ""))):
		var id = str(message.id)
		if message.get("retryable", false):
			# Transport/storage failures can leave an acknowledgement uncertain.
			# Retry the original ID instead of creating a second intention.
			_pending[id].sent = Time.get_ticks_msec() - 9000
			status_changed.emit(str(message.get("error", "Server is busy; retrying…")))
			return
		_pending.erase(id)
		map_stream.invalidate()
		command_finished.emit(id, message)
	else:
		if not map_stream.receive(message): terrain_stream.receive(message)

func _exit_tree():
	if network:
		network.disconnect_game()
