extends SceneTree

var failures = 0
var session: GameSession

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("NETWORK_OCEAN: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var args = OS.get_cmdline_user_args()
	var mode = args[0]
	var main = Node.new()
	main.name = "Main"
	root.add_child(main)
	session = GameSession.new()
	session.name = "Session"
	main.add_child(session)
	if mode == "host":
		check(await session.new_world(512, 42) == OK, "host generates ocean")
		check(session.network.host(int(args[1])) == OK, "host starts")
		var start: Array = session.world.generation_info.geography.island_groups[-1].start
		print("HOST_READY")
		for _attempt in range(300):
			await create_timer(0.05).timeout
			if session.world.get_cell(start[0], start[1], WorldTypes.Layer.FLOOR) == WorldTypes.Tile.CLEAN_FLOOR:
				break
		check(session.world.get_cell(start[0], start[1], WorldTypes.Layer.FLOOR) == WorldTypes.Tile.CLEAN_FLOOR, "client edit reaches an island in another archipelago")
		await create_timer(7.0).timeout
	else:
		check(session.network.join_game("127.0.0.1", int(args[1])) == OK, "client connects")
		for _attempt in range(300):
			await create_timer(0.05).timeout
			if session.network.ready_for_commands:
				break
		check(session.network.ready_for_commands and session.world != null, "full ocean snapshot arrives")
		if session.world:
			var expected = WorldData.new(512, 42)
			check(TerrainGenerator.new().generate(expected) == OK, "test-only expected world generates")
			var geography: Dictionary = session.world.generation_info.geography
			check(OceanGeography.valid(geography, 512) and geography == expected.generation_info.geography, "complete hierarchy transfers without client-side regeneration in production")
			var start: Array = geography.island_groups[-1].start
			if mode == "client":
				check(session.request_command({"type": "place_tile", "position": start, "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "remote island edit submitted")
				await create_timer(0.3).timeout
			WorldCommands.place_tile(expected, Vector2i(start[0], start[1]), WorldTypes.Tile.CLEAN_FLOOR)
			check(session.world.snapshot() == expected.snapshot(), "all ocean terrain, decorations, edits and geography agree on " + mode)
	session.network.disconnect_game()
	print("NETWORK_OCEAN_RESULT ", mode, ": ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
