extends SceneTree

var failures = 0
var view: SubViewport
var renderer: WorldRenderer
var directory = "res://builds/validation/landscape_transition_test"

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("LANDSCAPE_TRANSITION: " + message)

func show_width(width: float, focus: Vector2i = Vector2i(187,210)) -> void:
	var zoom = view.size.x / (width * 8.0)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - Vector2(focus - renderer.cell_origin) * 8.0 * zoom
	renderer._update_visible_chunks()

func settle(name: String) -> Image:
	var deadline = Time.get_ticks_msec() + 90000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "settled " + name)
	for i in range(4):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.save_png(directory.path_join(name + ".png"))
	return image

func capture(name: String) -> Image:
	await process_frame
	RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.save_png(directory.path_join(name + ".png"))
	return image

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.environment.enabled = false # Manual light comparisons use one fixed owner.
	renderer.set_animation_time(0.0)
	var fixture = IslandFixture.create(99,null,true)
	renderer.bind_world(fixture.world)
	show_width(200)
	await settle("close")
	show_width(300)
	var mixed = await settle("mixed")
	var weight = renderer.overview_weight
	check(weight > 0.1 and weight < 0.95, "intermediate scale genuinely uses both renderers")
	check(renderer._foliage_pass.output_visible() and renderer.overview_presented, "both registered layers are visible in the overlap band")
	# Freeze only presentation scheduling, keeping both GPU renderers alive.
	# Verify actual composition, rather than trusting a reported blend weight.
	renderer.set_process(false)
	renderer._foliage_pass.set_output_weight(1.0)
	var detail = await capture("detail-only")
	renderer._foliage_pass.set_output_weight(0.0)
	var landscape = await capture("landscape-only")
	var error = 0.0
	var distinct = 0
	var samples = 0
	for y in range(20,780,7):
		for x in range(20,1260,7):
			var a = detail.get_pixel(x,y)
			var b = landscape.get_pixel(x,y)
			var expected = a.lerp(b,weight)
			var actual = mixed.get_pixel(x,y)
			error += absf(expected.r-actual.r)+absf(expected.g-actual.g)+absf(expected.b-actual.b)
			distinct += int(absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b) > 0.08)
			samples += 1
	var mean_error = error / (samples * 3)
	check(distinct > 500, "comparison contains real differing terrain, water, objects and crowns")
	check(mean_error < 0.012, "actual composite continuously mixes the registered native and landscape images")
	renderer._foliage_pass.set_output_weight(1.0-weight)
	renderer.set_process(true)
	var weights = []
	show_width(520)
	for i in range(30):
		await process_frame
		weights.append(renderer.overview_weight)
	var wide_clear = await settle("wide")
	check(weights.any(func(value): return value > weight and value < 1.0), "outgoing handoff also contains an intermediate frame")
	check(renderer.overview_weight == 1.0, "full landscape endpoint is exact")
	check(renderer.interest.terrain.is_empty() and renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"wide view releases detail demand and disables full 3D rendering")
	check(not renderer._overview.individual_trees, "no individual trees at 500 cells or beyond")
	renderer.set_weather("snowy",0.0)
	var wide_snow = await settle("wide-snow")
	check(wide_snow.get_data() != wide_clear.get_data(), "stationary wide-view weather invalidates retained lighting and surface inputs")
	renderer.set_weather("clear",0.0)
	check((await settle("wide-thawed")).get_data() == wide_clear.get_data(), "clear weather restores exact stationary overview pixels after cached-input updates")
	var cache = renderer._overview.stats().surface_cache
	check(cache.used <= cache.capacity and cache.hits > 0, "authored terrain reuse stays within its cache budget")
	var builds = renderer._overview.builds
	var first_canopy: Vector3 = renderer._overview._material.get_shader_parameter("canopy_high")
	renderer.sun_slope = Vector2(0.7,0.8)
	var opposite = await settle("wide-opposite-sun")
	check(first_canopy.is_equal_approx(renderer._overview._material.get_shader_parameter("canopy_high")), "the painted canopy swatch stays fixed across directions")
	check(opposite.get_data() != wide_clear.get_data(), "directional sunlight still moves shadows across the landscape")
	renderer.sun_color = Color("ffb979")
	renderer.sun_energy = 0.6
	renderer.sun_slope = Vector2(0.9,0.2)
	var warm = await settle("wide-warm")
	check(renderer._overview.builds == builds, "live sun colour and direction do not rebuild geography")
	renderer.sun_energy = 0.0
	renderer.ambient_fill = 0.0
	var dark = await settle("wide-dark")
	check(dark.get_pixel(640,400).r < 0.01 and dark.get_data() != warm.get_data(), "wide canopy and terrain retain independent live radiance")
	renderer.sun_color = Color.WHITE
	renderer.sun_energy = 1.0
	renderer.ambient_fill = 1.0
	renderer.sun_slope = Vector2(-0.7,-0.8)
	show_width(200)
	var intermediate = 0
	var last = renderer.overview_weight
	var largest_step = 0.0
	for i in range(75):
		renderer.sun_slope = Vector2(0.6,float(i)/40.0-0.8)
		await process_frame
		var current = renderer.overview_weight
		if current > 0.03 and current < 0.97: intermediate += 1
		largest_step = maxf(largest_step,absf(current-last))
		last = current
	check(renderer.overview_weight < 0.01, "continuous sun updates cannot pin the returning view in landscape mode")
	renderer.sun_slope = Vector2(-0.7,-0.8)
	await settle("return-close")
	check(intermediate >= 3 and largest_step < 0.45, "warming completion fades in native detail across multiple frames")
	check(renderer.overview_weight < 0.01, "close endpoint recovers native rendering")
	# The old 500-cell boundary must not remove a visible tree layer in one step.
	var a = LandscapeTransition.tree_weight(1280.0/499.0,499.0)
	var b = LandscapeTransition.tree_weight(1280.0/500.0,500.0)
	check(absf(a-b) < 0.001, "tree-to-stand handoff has no 500-cell pop")
	if "--record" in OS.get_cmdline_user_args(): await record_zoom()
	var ocean = WorldData.new(0,99)
	ocean.chunks.assign(fixture.world.chunks)
	renderer.bind_world(ocean)
	show_width(300)
	var relative_mix = await settle("relative-mixed")
	var relative_weight = renderer.overview_weight
	renderer.set_process(false)
	renderer._foliage_pass.set_output_weight(1.0)
	var relative_detail = await capture("relative-detail")
	renderer._foliage_pass.set_output_weight(0.0)
	var relative_landscape = await capture("relative-landscape")
	var relative_error = 0.0
	var relative_samples = 0
	for y in range(20,780,9):
		for x in range(20,1260,9):
			var expected = relative_detail.get_pixel(x,y).lerp(relative_landscape.get_pixel(x,y),relative_weight)
			var actual = relative_mix.get_pixel(x,y)
			relative_error += absf(expected.r-actual.r)+absf(expected.g-actual.g)+absf(expected.b-actual.b)
			relative_samples += 3
	relative_error /= relative_samples
	check(relative_error < 0.012, "ocean camera-relative canvas uses the same continuous composition order")
	renderer._foliage_pass.set_output_weight(1.0-relative_weight)
	renderer.set_process(true)
	var report = {"failures":failures,"mixed_weight":weight,"composition_error":mean_error,"samples":samples,
		"different_samples":distinct,"return_intermediate_frames":intermediate,"largest_return_step":largest_step,"outgoing_weights":weights,
		"relative_composition_error":relative_error}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("LANDSCAPE_TRANSITION_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(report))
	# Drain this fixture's queued GPU-resource releases before desktop teardown.
	renderer.queue_free()
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	quit(int(failures > 0))

func record_zoom() -> void:
	var output = directory.path_join("zoom-frames")
	DirAccess.make_dir_recursive_absolute(output)
	var frames = []
	for i in range(91):
		var t = (1.0-cos(float(i)/90.0*TAU))*0.5
		var width = lerpf(200.0,640.0,t)
		show_width(width)
		for frame in range(2):
			await process_frame
			RenderingServer.force_draw(false)
		view.get_texture().get_image().save_png(output.path_join("%03d.png" % i))
		frames.append({"frame":i,"width":width,"weight":renderer.overview_weight,"target":renderer._overview_target,"coverage":renderer.has_complete_coverage()})
	FileAccess.open(directory.path_join("zoom-sweep.json"),FileAccess.WRITE).store_string(JSON.stringify(frames,"\t")+"\n")
