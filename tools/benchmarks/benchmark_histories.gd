extends SceneTree

# Each stop uses a real region key, island number and local cell. See
# docs/TERRAIN_GENERATION.md for the corresponding in-game coordinates.
const Capture = preload("res://tests/support/native_capture.gd")
const PLACES = [
	["mine", 12345, 19, [-47, -3], 474, 534],
	["orchard", 12345, 10, [-30, 1], 219, 229],
	["storm", 12345, 0, [-36, 11], 66, 185],
	["caldera", 12345, 2, [0, 0], 175, 237],
	["sanctuary", 12345, 33, [0, 0], 254, 484],
	["wild", 12345, 6, [0, 0], 106, 245],
	["port", 12345, 8, [0, 0], 233, 202],
]
var view: SubViewport
var renderer: WorldRenderer
var results: Array[Dictionary] = []

func _initialize() -> void: call_deferred("_run")

func camera(focus: Vector2, width: int) -> void:
	renderer.scale = Vector2.ONE * (view.size.x / (float(width) * WorldTypes.CELL_SIZE))
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * renderer.scale

func draw_frame() -> void:
	await process_frame
	RenderingServer.force_draw(false, 1.0 / 60.0)

func sample(label: String, focus: Vector2, width: int, frames: int, moving: bool) -> void:
	var times: Array[float] = []
	var gpu: Array[float] = []
	var rid := renderer._foliage_pass.viewport.get_viewport_rid()
	for i in 24: await draw_frame()
	var initial_meshes := renderer.meshes_built
	var start := Time.get_ticks_usec()
	var last := start
	for i in frames:
		if moving:
			var phase := TAU * float(i) / frames
			camera(focus + Vector2(9.0 * sin(phase), 4.0 * sin(2.0 * phase)), width)
		await draw_frame()
		var now := Time.get_ticks_usec()
		times.append(float(now - last) / 1000.0)
		last = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	times.sort()
	gpu.sort()
	var record := {"scene":label, "moving":moving, "width":width, "frames":frames,
		"meshes_built":renderer.meshes_built - initial_meshes,
		"fps":frames * 1000000.0 / (last - start), "p99_ms":times[ceili(frames*0.99)-1],
		"median_ms":times[frames/2], "max_ms":times[-1],
		"native_gpu_median_ms":gpu[frames/2] if gpu[-1] > 0.0 else null,
		"over_16ms":times.filter(func(t): return t > 1000.0 / 60.0).size()}
	results.append(record)
	print("TIMING ", JSON.stringify(record))

func capture_motion(prefix: String, frames: int) -> bool:
	# Include a final return to the initial clock, after all nested viewports
	# have advanced. Readbacks are deliberately outside the timing loop.
	for i in frames + 1:
		renderer.set_animation_time(float(i % frames) / 12.0)
		for j in 3: await draw_frame()
		var result := view.get_texture().get_image().save_png(prefix + "-%04d.png" % i)
		if result != OK: return false
	return true

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var folder := args[0]
	var frames := int(args[1]) if args.size() > 1 else 0
	var width := int(args[2]) if args.size() > 2 else 40
	var weather := args[3] if args.size() > 3 else "clear"
	var hour := float(args[4]) if args.size() > 4 else 13.0
	var places: Array = PLACES
	var motion := int(args[5]) if args.size() > 5 else 0
	if args.size() > 6:
		var selected: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[6]))
		if not selected is Array or selected.is_empty() or selected.any(func(p): return not p is Array or p.size() != 6):
			push_error("Expected at least one six-field camera location in " + args[6])
			quit(1)
			return
		places = selected
	var day := float(args[7]) if args.size() > 7 else 24.0
	DirAccess.make_dir_recursive_absolute(folder)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.render_loop_enabled = false
	view = SubViewport.new()
	view.size = Vector2i(1600,1000) if frames > 0 else Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	view.add_child(renderer)
	RenderingServer.viewport_set_measure_render_time(renderer._foliage_pass.viewport.get_viewport_rid(),true)
	for place in places:
		var fixture: Dictionary
		if place[3] is Array:
			fixture = IslandFixture.in_region(int(place[1]), Vector2i(place[3][0], place[3][1]), int(place[2]))
		else:
			fixture = IslandFixture.at_index(int(place[1]), int(place[2]), float(place[3]))
		if fixture.error != OK:
			quit(1)
			return
		renderer.bind_world(fixture.world)
		# Compare the same local hour, including across the date line.
		var longitude := WorldGeography.longitude(fixture.world.climate_offset.x + place[4])
		renderer.environment.fixed_days = day + hour / 24.0 - longitude / 360.0
		# A day-zero morning east of Greenwich may fall on the prior UTC
		# day. Negative values switch the renderer back to the live clock.
		if renderer.environment.fixed_days < 0.0:
			renderer.environment.fixed_days += WorldGeography.YEAR_DAYS
		renderer.set_weather(weather, 0.0)
		renderer.set_animation_time(0.0)
		var focus := Vector2(place[4], place[5])
		camera(focus, width)
		renderer.environment.update(renderer)
		if not await Capture.settle(self, renderer, 10):
			push_error("World failed to settle at " + str(place))
			quit(1)
			return
		var name := "%s-%s-%d" % [place[0], weather, width]
		if view.get_texture().get_image().save_png(folder.path_join(name+".png")) != OK:
			quit(1)
			return
		print("CAPTURE ", name)
		if motion > 0 and not await capture_motion(folder.path_join(name), motion):
			quit(1)
			return
		if frames > 0:
			renderer.set_animation_time(-1.0)
			await sample(name,focus,width,frames,false)
			await sample(name,focus,width,frames,true)
	if not results.is_empty():
		var file := FileAccess.open(folder.path_join("timing.json"), FileAccess.WRITE)
		file.store_string(JSON.stringify({"adapter":RenderingServer.get_video_adapter_name(),
			"resolution":[view.size.x,view.size.y], "weather":weather, "day":day, "hour":hour, "places":places,
			"clock":"live", "measurement":"Uncapped forced draws with a fixed sun after initial loading. Includes camera-driven mesh work. No network or readback during timing.",
			"samples":results},"\t")+"\n")
		file.close()
	view.queue_free()
	await process_frame
	print("HISTORIES_RESULT: PASS")
	quit()
