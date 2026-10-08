extends SceneTree

const SEED = 12345
var failures = 0
var session: GameSession
var results: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("NETWORK_INFINITE: " + message)

func _wait_until(predicate: Callable, seconds: float = 35.0) -> bool:
	var deadline = Time.get_ticks_msec() + int(seconds * 1000)
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	return predicate.call()

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 120
	var args = OS.get_cmdline_user_args()
	var mode = args[0]
	# Rejoining with the same credential must retain the same persistent home.
	var token = ("ocean-host" if mode == "host" else "ocean-late" if mode == "late" else "ocean-client").sha256_text()
	var main = Node.new()
	main.name = "Main"
	root.add_child(main)
	session = GameSession.new()
	session.name = "Session"
	session.local_player_token = token
	main.add_child(session)
	session.terrain_stream.prefetch_regions = 0
	session.command_finished.connect(func(_actor, sequence, error): results[sequence] = error)
	if mode == "host":
		await _host(int(args[1]))
	else:
		await _client(mode, int(args[1]))
	session.network.disconnect_game()
	print("NETWORK_INFINITE_RESULT ", mode, ": ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

func _host(port: int) -> void:
	check(await session.new_world(0, SEED) == OK, "host creates an unbounded ocean")
	check(session.network.host(port) == OK, "host starts")
	print("HOST_READY")
	var client_id = "ocean-client".sha256_text().sha256_text()
	check(await _wait_until(func():
		var claim = session.world.claims.home(client_id)
		return not claim.is_empty() and session.world.get_cell(claim.center[0], claim.center[1], 2) == WorldTypes.Tile.CLEAN_FLOOR), "host applies an edit on the client's distant home")
	var late_id = "ocean-late".sha256_text().sha256_text()
	check(session.assign_home(late_id) == OK, "host reserves a substantial island for a later player")
	check(await _wait_until(func():
		var claim = session.world.claims.home(late_id)
		return not claim.is_empty() and session.world.get_cell(claim.center[0], claim.center[1], 2) == WorldTypes.Tile.CLEAN_FLOOR, 70.0), "late player edits their reserved island")
	check(session.world.claims.homes.size() == 3, "reconnect never creates a duplicate claim")
	check(session.world.edit_snapshot().size() == 2, "only the two authorized edits reach the journal")
	var decoded = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(session.world))))
	check(decoded.error == OK and decoded.world.snapshot() == session.world.snapshot(), "multiplayer world persists identities and edits")
	await create_timer(1.0).timeout

func _client(mode: String, port: int) -> void:
	check(session.network.join_game("127.0.0.1", port) == OK, "client connects")
	check(await _wait_until(func(): return session.network.ready_for_commands), "procedural snapshot arrives")
	if not session.world:
		return
	var world = session.world
	check(world.is_ocean() and world.chunks.is_empty(), "transfer contains recipes and edits, without baseline terrain")
	var home = world.claims.home(session.local_player_id())
	check(not home.is_empty(), "client receives their persistent home")
	if home.is_empty():
		return
	var center = Vector2i(home.center[0], home.center[1])
	var expected = IslandClaims.new()
	expected.assign("ocean-host".sha256_text().sha256_text(), SEED, 1.0)
	expected.assign("ocean-client".sha256_text().sha256_text(), SEED, 1.0)
	if mode == "late":
		expected.assign(session.local_player_id(), SEED, 1.0)
	check(home == expected.home(session.local_player_id()), "initial, returning and late players keep the expected distinct islands")
	if mode == "rejoin":
		check(world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "returning player receives their earlier edit before loading terrain")
	var host_home = world.claims.home("ocean-host".sha256_text().sha256_text())
	check(session.request_command({"type": "place_tile", "position": host_home.center, "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "invalid territorial command reaches authority")
	check(await _wait_until(func(): return results.has(1)) and results.get(1) == ERR_UNAUTHORIZED, "server rejects editing another player's island")
	session.terrain_stream.request_view(Rect2i(center - Vector2i.ONE * 16, Vector2i.ONE * 33))
	check(await _wait_until(func(): return world.is_area_loaded(Rect2i(center - Vector2i.ONE * 16, Vector2i.ONE * 33))), "client independently streams their home")
	check(world.is_walkable(center), "client home has a usable interior")
	if mode != "rejoin":
		check(session.request_command({"type": "place_tile", "position": home.center, "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "owner submits a home edit")
		check(await _wait_until(func(): return results.has(2)) and results.get(2) == OK, "host streams terrain and acknowledges the authorized edit")
		check(world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "authoritative edit replicates")
	if mode == "client":
		check(await _wait_until(func(): return world.claims.homes.size() == 3), "live claim updates replicate to an already connected player")
	else:
		check(world.claims.homes.size() == 3, "later snapshot includes all persistent claims")
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	var recipe = OceanAtlas.recipe_for(home.island, SEED)
	var feature = OceanTerrain.generate_island(recipe, SEED, profile, session.content)
	var local = center - recipe.bounds.position
	check(world.elevation_at(center) == feature.heights[local.y * feature.world.map_size + local.x], "independently reconstructed bathymetry agrees exactly")
	await create_timer(0.3).timeout
