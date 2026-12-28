extends SceneTree

# Actual network client and production renderer; geographic selection happens
# in another process so the destination starts cold on both client and host.
var game
var output: String
var samples: Array[Dictionary] = []
var started: int
var failures = 0
var no_prefetch = false

func _initialize() -> void: call_deferred("_run")

func step() -> void:
	if no_prefetch and game != null: game.map.renderer._destination_since_usec = Time.get_ticks_usec()
	await process_frame
	RenderingServer.force_draw(false)

func wait_for(predicate: Callable, timeout: int = 60000) -> bool:
	var begin = Time.get_ticks_msec()
	while Time.get_ticks_msec()-begin < timeout:
		await step()
		if predicate.call(): return true
	return false

func width(cells: float) -> void:
	game.camera.cancel_controls()
	game.camera.zoom = Vector2.ONE * root.get_visible_rect().size.x / (cells * WorldTypes.CELL_SIZE)
	game.camera.target_zoom = game.camera.zoom
	game.camera.force_update_scroll()

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	output = args[1]
	DirAccess.make_dir_recursive_absolute(output)
	var target = Vector2i(int(args[2]),int(args[3]))
	var pause_ms = int(args[4]) if args.size()>4 else 333
	var noon = args.size() > 7 and args[7] == "1"
	var via = [int(args[8]), int(args[9])] if args.size() >= 11 else []
	var via_ms = int(args[10]) if not via.is_empty() else 0
	var headless = DisplayServer.get_name() == "headless"
	if headless:
		# The dummy display uses a tiny window regardless of --resolution.
		root.size = Vector2i(1280, 800)
	no_prefetch = args.size()>5 and args[5]=="1"
	var reference_pixels = PackedByteArray()
	if args.size()>6 and not args[6].is_empty(): reference_pixels = Image.load_from_file(args[6]).get_data()
	Engine.max_fps = 60
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	current_scene = game
	game.camera.input_enabled = false
	var renderer: WorldRenderer = game.map.renderer
	if noon: renderer.environment.fixed_days = 24.5 - WorldGeography.longitude(target.x) / 360.0
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.set_animation_time(0.0)
	game.session.local_player_token = Crypto.new().generate_random_bytes(32).hex_encode()
	game.session.connect_to_server("127.0.0.1",int(args[0]))
	if not await wait_for(func(): return game.session.world != null):
		push_error("DESTINATION: no welcome")
		quit(1)
		return
	width(60)
	var home_settled = await wait_for(func(): return renderer.is_idle())
	print("DESTINATION_HOME_SETTLED: ",home_settled)
	if not via.is_empty():
		game.camera.teleport_to_cell(Vector2i(via[0], via[1]))
		var arrived = Time.get_ticks_msec()
		while Time.get_ticks_msec() - arrived < via_ms: await step()
	width(3000)
	for _i in range(20): await step()
	game.camera.teleport_to_cell(target)
	var paused_at = Time.get_ticks_msec()
	while Time.get_ticks_msec()-paused_at < pause_ms: await step()
	# Start at the destination zoom-in, including terrain requests, host queue,
	# generation, transfer, mesh work and native presentation readiness.
	started = Time.get_ticks_usec()
	width(60)
	var terrain_ms = -1.0
	var detail_ms = -1.0
	var settled_ms = -1.0
	var pixels_ms = -1.0
	var first_sample = {}
	var frame_times = PackedFloat64Array()
	var previous = 0.0
	while Time.get_ticks_usec()-started < 60000000:
		await step()
		var elapsed = (Time.get_ticks_usec()-started)/1000.0
		frame_times.append(elapsed - previous)
		previous = elapsed
		var stats = renderer.stats()
		var received = game.session.world.is_area_loaded(renderer.visible_cell_rect())
		var detailed = not renderer.overview_active and stats.visible_missing == 0 and renderer.overview_weight == 0.0 and not renderer._foliage_pass.output_is_warming()
		var sample = {"msec":elapsed,"terrain":received,"detailed":detailed,"network":game.session.terrain_stream.stats(),"renderer":stats}
		if pixels_ms < 0.0 and not reference_pixels.is_empty() and stats.visible_missing == 0 and samples.size()%3 == 0:
			if root.get_texture().get_image().get_data() == reference_pixels: pixels_ms = elapsed
		if samples.is_empty(): first_sample = sample
		samples.append(sample)
		if received and terrain_ms < 0.0: terrain_ms = elapsed
		if detailed and detail_ms < 0.0:
			detail_ms = elapsed
		if detailed and renderer.is_idle():
			settled_ms = elapsed
			break
	# Synchronous GPU readback and PNG encoding can block a whole handoff.
	# Keep them out of the timed route, except for opt-in pixel comparisons.
	if not headless and settled_ms >= 0.0:
		root.get_texture().get_image().save_png(output.path_join("detail.png"))
	frame_times.sort()
	if not home_settled or terrain_ms < 0.0 or settled_ms < 0.0: failures += 1
	var report = {"failures":failures,"target":[target.x,target.y],"width":60,"terrain_ms":terrain_ms,"detail_ms":detail_ms,
		"via":via,"via_ms":via_ms,"headless":headless,
		"settled_ms":settled_ms,"exact_visible_pixels_ms":pixels_ms,"first":first_sample,"last":samples.back(),"samples":samples,
		"frame_ms":{"p50":frame_times[frame_times.size()/2],"p95":frame_times[ceili(frame_times.size()*0.95)-1],"max":frame_times[-1]},
		"network":"production gateway and simulation host","renderer":RenderingServer.get_current_rendering_method(),
		"home_settled":home_settled,"pause_ms":pause_ms,"destination_prefetch":not no_prefetch,"noon":noon}
	FileAccess.open(output.path_join("timing.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("DESTINATION_LOADING: ",JSON.stringify({"failures":failures,"terrain_ms":terrain_ms,"detail_ms":detail_ms,"settled_ms":settled_ms,"exact_visible_pixels_ms":pixels_ms}))
	game.session.network.disconnect_game()
	game.queue_free()
	await process_frame
	print("DESTINATION_BENCH_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(int(failures>0))
