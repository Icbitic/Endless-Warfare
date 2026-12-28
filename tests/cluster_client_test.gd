extends SceneTree

var failures = 0
var game
var welcomes = 0
var responses: Array[Dictionary] = []
func _initialize():
	call_deferred("_run")
func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("CLIENT: " + message)

func wait_until(predicate: Callable, seconds: float = 45.0) -> bool:
	var deadline = Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await create_timer(0.02).timeout
	return false

func _run():
	var args = OS.get_cmdline_user_args()
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	current_scene = game
	game.session.local_player_token = Crypto.new().generate_random_bytes(32).hex_encode()
	game.session.world_replaced.connect(func(_world): welcomes += 1)
	game.session.command_finished.connect(func(_id, result): responses.append(result))
	var ca = args[1] if args.size() > 1 else ""
	check(game.session.connect_to_server("127.0.0.1", int(args[0]), not ca.is_empty(), ca) == OK, "production client connects")
	if not await wait_until(func(): return game.session.world != null):
		check(false, "client welcome deadline")
		quit(1)
		return
	var home: Dictionary = game.session.home.duplicate(true)
	var center = Vector2i(home.center[0], home.center[1])
	check(await wait_until(func(): return game.session.world.is_area_loaded(Rect2i(center - Vector2i.ONE, Vector2i.ONE * 3))), "client receives its home from authoritative chunks")
	check(game.session.world.is_walkable(center), "home has a usable clear interior")
	check(game.session.request_command({"type": "place_tile", "position": [center.x, center.y], "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "client submits a construction intention")
	check(await wait_until(func(): return not responses.is_empty()) and responses[0].get("ok", false), "server acknowledges durable construction")
	check(await wait_until(func(): return game.session.world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR), "replication refreshes the changed chunk")
	# Repeated destination changes must replace queued work, not build a backlog
	# that is drained before the camera's final view can complete.
	for step in range(12):
		game.camera.teleport_to_cell(center + Vector2i(step * 128, step * 64))
		await create_timer(0.03).timeout
	var settled_at = Time.get_ticks_msec()
	var distant = Vector2i(-750000000, 314159264)
	game.camera.teleport_to_cell(distant)
	check(await wait_until(func(): return game.session.world.is_area_loaded(Rect2i(distant, Vector2i.ONE))), "distant signed terrain streams without intervening world allocation")
	check(await wait_until(func(): return game.session.world.is_area_loaded(game.map.renderer.visible_cell_rect())), "the final viewport fills after rapid camera travel")
	var terrain_msec = Time.get_ticks_msec() - settled_at
	check(await wait_until(func(): return game.map.renderer.stats().visible_missing == 0), "visible meshes complete after rapid camera travel")
	check(game.session.world.chunks.size() <= TerrainStream.MAX_CHUNKS and game.session.terrain_stream.desired.size() <= TerrainStream.MAX_DESIRED, "travel retains only a bounded terrain working set")
	print("CAMERA_STREAMING: ", {"terrain_msec": terrain_msec, "settle_msec": Time.get_ticks_msec() - settled_at, "network": game.session.terrain_stream.stats(), "renderer": game.map.renderer.stats()})
	game.session.network.wire.close("Test connection interruption")
	check(await wait_until(func(): return welcomes >= 2), "production client automatically reconnects")
	check(game.session.home == home, "reconnection preserves its permanent island claim")
	check(await wait_until(func(): return game.session.world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR), "reconnection restores committed construction")
	if DisplayServer.get_name() != "headless":
		check(await wait_until(func(): return game.map.renderer.is_idle()), "production renderer settles")
		for _frame in range(6):
			await process_frame
		RenderingServer.force_draw(false)
		var image = root.get_texture().get_image()
		var path = args[2] if args.size() > 2 else "/tmp/endless-cluster-client.png"
		check(image.save_png(path) == OK, "connected game screenshot saved")
	print("CLIENT_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)
