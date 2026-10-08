extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 120
	var session = GameSession.new()
	root.add_child(session)
	session.terrain_stream.set_process(false)
	var failures = 0
	var error = await session.new_world(0, 12345)
	if error != OK:
		push_error("Packed ocean generation failed: " + str(error))
		quit(1)
		return
	var world = session.world
	var home = world.claims.home(session.local_player_id())
	var cell = Vector2i(home.center[0], home.center[1])
	if not world.is_walkable(cell) or world.elevation_at(cell) <= 0.0:
		failures += 1
	world.set_cell(cell.x, cell.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	world.set_cell(-750000000, 314159265, 0, WorldTypes.Tile.LAND)
	var camera = {"position": [0.0, 0.0], "zoom": [2.0, 2.0], "origin": [-750000000, 314159264]}
	var directory = "user://packed-ocean-" + str(OS.get_process_id())
	if SaveService.save_game(directory, world, camera, 123) != OK:
		failures += 1
	else:
		var loaded = SaveService.load_game(directory)
		if loaded.error != OK or loaded.world.snapshot() != world.snapshot() or loaded.camera != camera:
			failures += 1
	if DirAccess.dir_exists_absolute(directory):
		for name in DirAccess.get_files_at(directory):
			DirAccess.remove_absolute(directory.path_join(name))
		DirAccess.remove_absolute(directory)
	print("INFINITE_PACKED_RESULT: ", "PASS" if failures == 0 else "FAIL")
	if failures:
		push_error("Packed ocean generation / persistence regression")
	quit(0 if failures == 0 else 1)
