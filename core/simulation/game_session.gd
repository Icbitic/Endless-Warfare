class_name GameSession
extends Node

signal world_replaced(world: WorldData)
signal command_finished(actor: int, sequence: int, error: int)
signal tick_completed(tick: int)
signal status_changed(message: String)

const TICK_SECONDS = 0.05
const MAX_COMMANDS_PER_TICK = 32
const MAX_PENDING_COMMANDS = 256
var world: WorldData
var pathfinder = WorldPathfinder.new()
var tick: int = 0
var paused: bool = false
var world_origin_remote: bool = false
var network: ColonyNetwork
var terrain_stream: TerrainStream
var mod_configuration = ModConfiguration.empty()
var content: ContentRegistry = mod_configuration.content
var mod_runtime: ModRuntime
var _commands: Array[Dictionary] = []
var _accumulator: float = 0.0
var _generation_thread: Thread
var _sequence: int = 0
var local_player_token: String = Crypto.new().generate_random_bytes(32).hex_encode()
var peer_players: Dictionary = {}

func local_player_id() -> String:
	return local_player_token.sha256_text()

func assign_home(player: String) -> Error:
	if not is_authority() or not world or not world.is_ocean():
		return ERR_UNAVAILABLE
	return world.claims.assign(player, world.world_seed, world.generation_info.profile.ocean_density, world.generation_info.profile.get("ocean_island_scale", 1.0), world.generation_info.profile.get("ocean_cluster_layout", 0))

func _ready():
	terrain_stream = TerrainStream.new()
	terrain_stream.name = "TerrainStream"
	add_child(terrain_stream)
	mod_runtime = ModRuntime.new(self, mod_configuration)
	network = ColonyNetwork.new()
	network.name = "Network"
	network.session = self
	add_child(network)

func configure_mods(configuration: ModConfiguration) -> Error:
	if world != null or is_generating() or (network and multiplayer.has_multiplayer_peer() and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		return ERR_BUSY
	if not configuration or not configuration.sealed:
		return ERR_INVALID_DATA
	if mod_runtime:
		mod_runtime.shutdown()
	mod_configuration = configuration
	content = configuration.content
	mod_runtime = ModRuntime.new(self, configuration)
	return OK

func is_generating() -> bool:
	return _generation_thread != null and _generation_thread.is_started()

func is_authority() -> bool:
	return not multiplayer.has_multiplayer_peer() or multiplayer.is_server()

func new_world(size: int, seed_value: int, generation_profile: TerrainGenerationProfile = null) -> Error:
	if not is_authority() or (_generation_thread and _generation_thread.is_started()):
		return ERR_BUSY
	if (size != 0 and size < 16) or size > WorldTypes.MAX_WORLD_SIZE or seed_value < 0 or seed_value > 2147483647:
		return ERR_INVALID_PARAMETER
	var profile = generation_profile.copy() if generation_profile else TerrainGenerationProfile.new()
	if profile == null or (size == 0 and profile.ocean_density <= 0.0):
		return ERR_INVALID_PARAMETER
	status_changed.emit("Generating world...")
	_generation_thread = Thread.new()
	var error = _generation_thread.start(_generate.bind(size, seed_value, profile))
	if error != OK:
		_generation_thread = null
		return error
	while _generation_thread.is_alive():
		await get_tree().process_frame
	var generated: WorldData = _generation_thread.wait_to_finish()
	_generation_thread = null
	if generated == null:
		status_changed.emit("World generation failed")
		return ERR_CANT_CREATE
	error = replace_world(generated, 0, false, false)
	if error != OK:
		return error
	status_changed.emit("World ready")
	return OK

func _generate(size: int, seed_value: int, profile: TerrainGenerationProfile) -> WorldData:
	var result = WorldData.new(size, seed_value, content)
	var generator = TerrainGenerator.new()
	var error = generator.generate_streamed(result, profile) if (size == 0 or size >= ProceduralTerrain.MIN_WORLD_SIZE) and profile.ocean_density > 0.0 else generator.generate(result, profile)
	return result if error == OK else null

func replace_world(value: WorldData, saved_tick: int, remote: bool = false, saved_paused: Variant = null) -> Error:
	if value == null or saved_tick < 0 or saved_tick > 9007199254740991 or (saved_paused != null and not saved_paused is bool):
		return ERR_INVALID_PARAMETER
	if value.content.fingerprint() != content.fingerprint():
		return ERR_UNAVAILABLE
	if value.is_ocean() and (not value.is_procedural() or not TerrainGenerationProfile.valid_metadata(value.generation_info, 0)):
		return ERR_INVALID_PARAMETER
	if value.is_ocean() and not remote and is_authority():
		var claim_error = value.claims.assign(local_player_id(), value.world_seed, value.generation_info.profile.ocean_density, value.generation_info.profile.get("ocean_island_scale", 1.0), value.generation_info.profile.get("ocean_cluster_layout", 0))
		if claim_error != OK:
			return claim_error
	if mod_runtime:
		mod_runtime.shutdown()
	world = value
	world_origin_remote = remote
	tick = saved_tick
	if saved_paused != null:
		paused = saved_paused
	_commands.clear()
	_accumulator = 0.0
	pathfinder.bind_world(world)
	terrain_stream.bind_world(world)
	mod_runtime = ModRuntime.new(self, mod_configuration)
	mod_runtime.bind_world(world)
	world_replaced.emit(world)
	return OK

func request_command(command: Dictionary) -> Error:
	_sequence += 1
	if is_authority():
		return enqueue_command(command, 1, _sequence)
	return network.send_command(command, _sequence)

func enqueue_command(command: Dictionary, actor: int, sequence: int) -> Error:
	if not is_authority() or world == null:
		return ERR_UNAUTHORIZED
	if _commands.size() >= MAX_PENDING_COMMANDS:
		return ERR_BUSY
	var error = validate_command(command, actor)
	if error != OK:
		command_finished.emit(actor, sequence, error)
		return error
	var pin = "command:%d:%d" % [actor, sequence]
	var area = _command_area(command)
	if area.has_area():
		error = terrain_stream.pin_area(pin, area)
		if error != OK:
			command_finished.emit(actor, sequence, error)
			return error
	_commands.append({"command": command.duplicate(true), "actor": actor, "sequence": sequence, "pin": pin, "issued": Time.get_ticks_msec()})
	return OK

func _command_area(command: Dictionary) -> Rect2i:
	if command.get("type") in ["place_tile", "interact"]:
		return Rect2i(Vector2i(command.position[0], command.position[1]) - Vector2i.ONE, Vector2i.ONE * 3)
	return Rect2i()

func validate_command(command: Dictionary, actor: int) -> Error:
	if not world or not command.get("type") is String or not ModData.bounded_value(command):
		return ERR_INVALID_PARAMETER
	match command.type:
		"place_tile":
			if command.size() != 3 or not world.valid_position(command.get("position")):
				return ERR_INVALID_PARAMETER
		"pause":
			if command.size() != 2:
				return ERR_INVALID_PARAMETER
			return OK if actor == 1 and command.get("paused") is bool else ERR_UNAUTHORIZED
		"interact":
			if command.size() != 3 or not world.valid_position(command.get("position")) or not SaveService.integer(command.get("layer"), 1, 5):
				return ERR_INVALID_PARAMETER
		_:
			return mod_runtime.validate_command(command, actor)
	if command.type == "place_tile" and not SaveService.integer(command.get("tile"), 0, content.count() - 1):
		return ERR_INVALID_PARAMETER
	if world.is_ocean() and command.type in ["place_tile", "interact"]:
		var player: String = local_player_id() if actor == 1 else peer_players.get(actor, "")
		var position_cell = Vector2i(command.position[0], command.position[1])
		for claim in world.claims.homes.values():
			if claim.player == player:
				continue
			var recipe = OceanAtlas.recipe_for(claim.island, world.world_seed, world.generation_info.profile.ocean_density, world.generation_info.profile.get("ocean_island_scale", 1.0), world.generation_info.profile.get("ocean_cluster_layout", 0))
			if recipe.bounds.has_point(position_cell):
				return ERR_UNAUTHORIZED
	return OK

func _physics_process(delta: float):
	if not world or not is_authority():
		return
	_accumulator = minf(_accumulator + delta, TICK_SECONDS * 4)
	while _accumulator >= TICK_SECONDS:
		_accumulator -= TICK_SECONDS
		step()

func step():
	if world == null or not is_authority():
		return
	var processed = 0
	var available = mini(_commands.size(), MAX_COMMANDS_PER_TICK)
	while not _commands.is_empty() and processed < available:
		var request = _commands.pop_front()
		processed += 1
		if not world.is_area_loaded(_command_area(request.command)):
			if Time.get_ticks_msec() - request.issued < 30000:
				_commands.append(request)
				continue
			terrain_stream.unpin(request.pin)
			command_finished.emit(request.actor, request.sequence, ERR_TIMEOUT)
			continue
		var error = validate_command(request.command, request.actor)
		if error == OK:
			error = _apply_command(request.command, request.actor)
		command_finished.emit(request.actor, request.sequence, error)
		terrain_stream.unpin(request.pin)
	mod_runtime.synchronize()
	if not paused:
		tick += 1
		mod_runtime.tick(tick)
		tick_completed.emit(tick)

func _apply_command(command: Dictionary, actor: int) -> Error:
	match command.type:
		"place_tile":
			var pos = Vector2i(command.position[0], command.position[1])
			return WorldCommands.place_tile(world, pos, int(command.tile))
		"pause":
			paused = command.paused
		"interact":
			return mod_runtime.interact(Vector2i(command.position[0], command.position[1]), int(command.layer), actor)
		_:
			return mod_runtime.execute_command(command, actor)
	return OK

func _exit_tree():
	if mod_runtime:
		mod_runtime.shutdown()
	if _generation_thread and _generation_thread.is_started():
		_generation_thread.wait_to_finish()
