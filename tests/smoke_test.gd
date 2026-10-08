extends SceneTree

var failures = 0
var game

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("SMOKE: " + message)

func wait_for_view():
	# Native windows can run uncapped when drawing is suspended. A frame count
	# can expire before worker meshes finish, so retain a real four-second limit.
	var deadline = Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if game.map.renderer.is_idle():
			return
	check(false, "view streaming timed out")

func _run():
	var settings = root.get_node("Settings")
	settings.saven_path = "user://architecture-smoke-" + str(OS.get_process_id())
	settings.save_before_quit = false
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	# This model/view fixture injects its own camera action. Desktop focus can
	# cancel it while another app is foreground; real focus cancellation is
	# covered by camera_test and desktop_controls_test instead.
	game.camera.get_window().focus_exited.disconnect(game.camera._on_focus_exited)
	game.camera.get_window().focus_entered.disconnect(game.camera._on_focus_entered)
	game.camera._on_focus_entered()
	current_scene = game
	check(await game.session.new_world(256, 12345) == OK, "background generation")
	await wait_for_view()
	var world: WorldData = game.session.world
	check(world.chunks.size() > 0, "world chunks generated")
	check(game.map.renderer.active_chunks.size() <= 64, "only visible chunks active")
	check(game.map.renderer.visible_plant_count() > 0, "visible plants rendered")
	check(get_nodes_in_group("Persist").is_empty(), "view objects are not persistence state")

	# Model edits work independently of scene/view presence.
	for x in range(128, 136):
		WorldCommands.place_tile(world, Vector2i(x, 128), WorldTypes.Tile.LAND)
	for tile in range(WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.BLACK_WALL + 1):
		check(WorldCommands.place_tile(world, Vector2i(128, 128), tile) == OK, "paint tile " + str(tile))
	check(not world.is_walkable(Vector2i(128, 128)), "wall blocks navigation")
	WorldCommands.place_tile(world, Vector2i(128, 128), WorldTypes.Tile.WATER)
	check(not world.has_cell(128, 128, WorldTypes.Layer.WALL), "water removes wall data")
	check(not world.is_walkable(Vector2i(128, 128)), "water remains blocked")
	WorldCommands.place_tile(world, Vector2i(255, 255), WorldTypes.Tile.LAND)
	check(WorldCommands.place_tile(world, Vector2i(255, 255), WorldTypes.Tile.BLACK_WALL) == OK, "world edge edit")
	check(WorldCommands.place_tile(world, Vector2i(-1, 0), 0) == ERR_INVALID_PARAMETER, "bounds validation")
	check(game.session.pathfinder.find_path(Vector2i(129, 128), Vector2i(135, 128)).error == OK, "navigation independent of views")

	var console = root.get_node("Console")
	console.execute("sett 130 128 0; setpa 130 128 2; setfl 130 128 6")
	await create_timer(0.15).timeout
	await wait_for_view()
	check(world.get_cell(130, 128, WorldTypes.Layer.PATH) == 2, "console edit applied by authority")
	check(game.map.renderer.rendered_tile(Vector2i(130, 128), WorldTypes.Layer.FLOOR) == WorldTypes.Tile.CLEAN_FLOOR, "view follows model edit")
	console.execute("osinfo; help; commands; history; tpd mid; worldstats")
	check(console.registry.autocomplete("saveg") == "savegame", "console autocomplete")
	check(console.history.size() > 0, "console history records executed commands")
	console.toggle_console()
	await create_timer(0.3).timeout
	check(console.get_node("ConsoleBox").visible, "console opens")
	console.toggle_console()
	await create_timer(0.3).timeout
	check(not console.get_node("ConsoleBox").visible, "console closes")

	# Unload/reload the center; offscreen editing and simulation state survive.
	var revision = world.revision
	game.camera.teleport_to_cell(Vector2i(16, 16))
	await create_timer(0.6).timeout
	await wait_for_view()
	check(world.revision == revision, "unloading views does not mutate world")
	WorldCommands.place_tile(world, Vector2i(131, 128), WorldTypes.Tile.DIRT_ROAD)
	game.camera.teleport_to_cell(Vector2i(128, 128))
	await create_timer(0.6).timeout
	await wait_for_view()
	check(game.map.renderer.rendered_tile(Vector2i(131, 128), WorldTypes.Layer.PATH) == WorldTypes.Tile.DIRT_ROAD, "offscreen change appears on reload")

	var event = InputEventAction.new()
	event.action = "zoom_in"
	event.pressed = true
	game.camera._unhandled_input(event)
	await create_timer(0.3).timeout
	check(game.camera.zoom.x > 2.0, "zoom direction")
	var expected_zoom = game.camera.zoom.x
	game.session.paused = true
	var expected = world.snapshot()
	check(game.save_game() == OK, "atomic save succeeds")
	check(game.load_game() == OK, "validated load succeeds")
	check(game.session.world.snapshot() == expected, "all world data survives save/reload")
	check(game.session.paused, "pause state persisted")
	check(is_equal_approx(game.camera.zoom.x, expected_zoom), "camera persisted")
	check(game.save_game() == OK, "second save succeeds")
	check(FileAccess.file_exists(settings.saven_path.path_join(SaveService.FILE_NAME + ".bak")), "verified independent backup retained")
	var original_world = game.session.world
	var database = SQLite.new()
	database.verbosity_level = 0
	database.path = settings.saven_path.path_join(SaveService.FILE_NAME)
	check(database.open_db() and database.query("PRAGMA user_version=999"), "future save fixture")
	database.close_db()
	check(game.load_game() != OK and game.session.world == original_world, "bad save leaves live state intact")
	if "--visual" in OS.get_cmdline_user_args():
		await wait_for_view()
		# Occluded desktop windows can suspend automatic drawing.
		RenderingServer.force_draw(false)
		check(root.get_texture().get_image().save_png("/tmp/endless-warfare-game.png") == OK, "game capture saved")
		console.toggle_console()
		await create_timer(0.3).timeout
		RenderingServer.force_draw(false)
		check(root.get_texture().get_image().save_png("/tmp/endless-warfare-console.png") == OK, "console capture saved")
	# Exercise the actual console callback and background replacement workflow.
	# This fixture uses a private save directory with autosave disabled.
	var previous_world = game.session.world
	console.execute("newworld 8 12345")
	check(game.session.world == previous_world and game.session.paused, "invalid newworld command preserves the paused world")
	console.execute("newworld 64 777")
	for _frame in range(240):
		await process_frame
		if game.session.world != previous_world:
			break
	check(game.session.world != previous_world and game.session.world.map_size == 64 and game.session.world.world_seed == 777, "newworld console command generates and replaces the world")
	check(game.session.world.generation_info.get("version") == TerrainGenerationProfile.VERSION and not game.session.paused, "newworld starts the current generator and resumes simulation")
	await wait_for_view()
	ModFixture.remove_tree(settings.saven_path)
	print("SMOKE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
