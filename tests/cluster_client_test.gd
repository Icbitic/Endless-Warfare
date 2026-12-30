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

func check_landing(world: WorldData, cell: Vector2i):
	var terrain = world.get_cell(cell.x, cell.y, WorldTypes.Layer.TERRAIN)
	check(world.content.has_flag(terrain, ContentCatalog.Flag.WALKABLE), "landing at %s has solid ground" % cell)
	for layer in range(1, WorldTypes.LAYER_COUNT):
		var overlay = world.get_cell(cell.x, cell.y, layer)
		check(not world.content.has_flag(overlay, ContentCatalog.Flag.BLOCKS_MOVEMENT), "landing at %s is clear on layer %d" % [cell, layer])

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
	# Exercise the first visit without reading or changing the player's cache.
	game.session.world_replaced.connect(func(incoming):
		incoming.pages.archive_dir = ""
		welcomes += 1
	)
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
	var coords = WorldData.chunk_at(center)
	var world: WorldData = game.session.world
	var tradition: int = world.chunks[coords].tradition
	check(tradition > 0 and tradition <= BuiltinContent.REGIONAL_MUSIC.size(), "server supplies a valid home tradition")
	var area = Rect2i(coords*32,Vector2i(32,32))
	var pages = {}
	if not await wait_until(func(): return world.pages.collect(area,1,pages)):
		check(false, "home detail page deadline %s" % world.pages.stats())
		quit(1)
		return
	var fields = RenderKernel.new().map_fields(area,1,pages)
	var base = fields.chunks[coords]
	check(base.terrain == world.chunks[coords].terrain and base.objects == world.chunks[coords].objects and base.settlement == world.chunks[coords].settlement, "authoritative map and gameplay agree on terrain, planting and settlement")
	for i in 1024:
		if (fields.heights[i] > 0) != (world.chunks[coords].elevation[i] > 0):
			check(false,"home shoreline agrees")
			break
	for step in [4,8,16,64,256,1024]:
		var window = Rect2i(Vector2i(WorldTypes.floor_div(center.x,step),WorldTypes.floor_div(center.y,step))*step,Vector2i.ONE*step)
		var tiles = {}
		check(await wait_until(func(): return world.pages.collect(window,step,tiles)),"received scale %d" % step)
		var sample = RenderKernel.new().map_fields(window,step,tiles)
		check(sample.heights.size() == 1,"renders structured page %d" % step)
		var count = world.pages.request_count
		check(world.pages.collect(window,step,{}) and world.pages.request_count == count,"warm view uses cache at %d" % step)
	print("MAP_STREAMING: ",world.pages.stats())
	check_landing(world, center)
	check(game.session.request_command({"type": "place_tile", "position": [center.x, center.y], "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "client submits a construction intention")
	check(await wait_until(func(): return not responses.is_empty()) and responses[0].get("ok", false), "server acknowledges durable construction")
	check(await wait_until(func(): return game.session.world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR), "replication refreshes the changed chunk")
	# Repeated destination changes must replace queued work, not build a backlog
	# that is drained before the camera's final view can complete.
	for step in range(12):
		game.camera.teleport_to_cell(center + Vector2i(step * 128, step * 64))
		await create_timer(0.03).timeout
	var settled_at = Time.get_ticks_msec()
	var distant = Vector2i(-726384, 50864) # seed 12345, island -59:4/6
	game.camera.teleport_to_cell(distant)
	check(await wait_until(func(): return game.session.world.is_area_loaded(Rect2i(distant, Vector2i.ONE))), "distant signed terrain streams without intervening world allocation")
	check(await wait_until(func(): return game.session.world.is_area_loaded(game.map.renderer.visible_cell_rect())), "the final viewport fills after rapid camera travel")
	check_landing(world, distant)
	var terrain_msec = Time.get_ticks_msec() - settled_at
	check(await wait_until(func(): return game.map.renderer.stats().visible_missing == 0), "visible meshes complete after rapid camera travel")
	check(game.session.world.chunks.size() <= TerrainStream.MAX_CHUNKS and game.session.terrain_stream.desired.size() <= TerrainStream.MAX_DESIRED, "travel retains only a bounded terrain working set")
	print("CAMERA_STREAMING: ", {"terrain_msec": terrain_msec, "settle_msec": Time.get_ticks_msec() - settled_at, "network": game.session.terrain_stream.stats(), "renderer": game.map.renderer.stats()})
	game.session.network.wire.close("Test connection interruption")
	check(await wait_until(func(): return welcomes >= 2), "production client automatically reconnects")
	check(game.session.home == home, "reconnection preserves its permanent island claim")
	check(await wait_until(func(): return game.session.world.get_cell(center.x, center.y, 2) == WorldTypes.Tile.CLEAN_FLOOR), "reconnection restores committed construction")
	check(game.session.world.chunks[coords].tradition == tradition, "reconnection preserves the regional identity")
	if DisplayServer.get_name() != "headless":
		check(await wait_until(func(): return game.map.renderer.is_idle()), "production renderer settles")
		for _frame in range(6):
			await process_frame
		RenderingServer.force_draw(false)
		var image = root.get_texture().get_image()
		var path = args[2] if args.size() > 2 else "/tmp/ew-cluster-client.png"
		check(image.save_png(path) == OK, "connected game screenshot saved")
		for width in [64, 400, 1200, 1400, 6000, 120000]:
			if width == 1400:
				# A live, cursor-speed reversal just beyond the island survey.
				# Sampling only the settled frame misses a one-frame atlas flash.
				var chart = game.map.renderer._overview
				for span in [1250,1300,1375,1450,1550,1450,1320,1240,1300,1350]:
					var scale = float(root.size.x)/(span*WorldTypes.CELL_SIZE)
					game.camera.restore_view(game.camera.position,Vector2.ONE*scale,game.camera.cell_origin)
					await process_frame
					check(chart._stride in [2,4] and chart.has_coverage(game.map.renderer.visible_cell_rect()),
						"island coverage remains live across the chart threshold at %d" % span)
			game.camera.restore_view(game.camera.position, Vector2.ONE * float(root.size.x) / (float(width) * WorldTypes.CELL_SIZE), game.camera.cell_origin)
			await create_timer(0.2).timeout
			check(await wait_until(func(): return game.map.renderer.is_idle(), 18.0), "settled chart %d" % width)
			await create_timer(0.4).timeout
			RenderingServer.force_draw(false)
			check(root.get_texture().get_image().save_png(path.get_basename()+"-%d.png" % width) == OK,"chart capture")
			var frames = PackedInt64Array()
			for frame in 120:
				var before = Time.get_ticks_usec()
				game.camera.position.x += 1.0 / game.camera.zoom.x
				await process_frame
				frames.append(Time.get_ticks_usec()-before)
			frames.sort()
			var elapsed := 0
			var over_budget := 0
			for usec in frames:
				elapsed += usec
				if usec > 1000000.0 / 60.0: over_budget += 1
			var count := frames.size()
			print("PAN_FPS ", width, " ", count * 1000000.0 / elapsed,
				" p99=", frames[ceili(count * 0.99) - 1], " over=", over_budget, " cap=", Engine.max_fps)
			print("PAN width=", width, " median_us=", frames[count >> 1],
				" p95_us=", frames[ceili(count * 0.95) - 1], " map=", game.session.world.pages.stats())
	print("CLIENT_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)
