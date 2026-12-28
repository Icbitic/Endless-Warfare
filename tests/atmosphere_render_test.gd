extends SceneTree

var failures = 0
var renderer: WorldRenderer
var view: SubViewport
var directory = "res://builds/validation/atmosphere_render_test"

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ATMOSPHERE: " + message)

func image(draw_only: bool = false) -> Image:
	for i in range(5):
		if not draw_only: await process_frame
		RenderingServer.force_draw(false)
	return view.get_texture().get_image()

func changes(a: Image, b: Image) -> int:
	var count = 0
	for y in range(0,a.get_height(),2):
		for x in range(0,a.get_width(),2):
			count += int(a.get_pixel(x,y) != b.get_pixel(x,y))
	return count

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	check(RenderingServer.get_current_rendering_method() == "forward_plus", "requires native Forward+")
	view = SubViewport.new()
	view.size = Vector2i(544,544)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.position = Vector2(16,16)
	renderer.water_effects = false
	renderer.wind_strength = 0.0
	renderer.cloud_scale = 96.0
	renderer.cloud_spacing = 128
	renderer.cloud_height = 64.0
	renderer.cloud_speed = 2.5
	renderer.cloud_coverage = 1.0
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.set_presentation_parameter("prop_motion_enabled",false)
	var world = WorldData.new(64,29)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64): world.set_cell(x,y,0,WorldTypes.Tile.LAND)
	world.set_cell(22,28,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	world.set_cell(26,30,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 30000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "world settles")
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	check(renderer._foliage_pass.atmosphere.volume == null, "disabled volumetrics allocate no FogVolume")
	var clear = await image()
	clear.save_png(directory.path_join("clear.png"))
	renderer.cloud_shadows = true
	var phase = 0.0
	var shadowed: Image
	for t in range(0,1025,64):
		phase = float(t)
		renderer.set_animation_time(phase)
		shadowed = await image()
		if changes(clear,shadowed) > 1000: break
	check(changes(clear,shadowed) > 1000, "real cloud geometry casts on the ground")
	shadowed.save_png(directory.path_join("clouds.png"))
	renderer.volumetric_lighting = true
	var fog = await image()
	check(renderer._foliage_pass.atmosphere.volume != null, "enabling volumetrics creates its optional resources once")
	fog.save_png(directory.path_join("clouds-and-rays.png"))
	check(changes(shadowed,fog) > 1000, "volumetric scattering reaches the actual native viewport")
	var static_pixels = fog.get_data() == (await image()).get_data()
	check(static_pixels, "paused air and clouds do not flicker")
	var air = renderer._foliage_pass.atmosphere
	check(air.supported and air.environment.volumetric_fog_enabled, "Forward+ native fog is active")
	check(not air.environment.volumetric_fog_temporal_reprojection_enabled, "no temporal ghosting")
	air.sun.light_volumetric_fog_energy = 0.0
	# Draw the direct-light ablation before presentation owners reconcile
	# their public atmosphere settings on the next process tick.
	var extinction = await image(true)
	check(changes(extinction,fog) > 300, "visible shafts come from the light's volumetric scattering")
	air.sun.light_volumetric_fog_energy = renderer.atmosphere_strength * 3.0
	renderer.sun_color = Color("ffbb77")
	var warm = await image()
	check(changes(warm,fog) > 1000, "sun colour remains dynamic")
	renderer.sun_color = Color.WHITE
	renderer.volumetric_lighting = false
	check(shadowed.get_data() == (await image()).get_data(), "disabling air restores the exact clear-air surface image")
	renderer.cloud_shadows = false
	check(clear.get_data() == (await image()).get_data(), "disabling atmosphere and clouds restores the baseline")
	check(renderer.meshes_built == builds, "weather does not rebuild terrain or tree geometry")
	check(world.snapshot() == saved, "weather does not modify simulation data")
	check(renderer._foliage_pass.water_reflection_pass.camera.environment != air.environment,
		"reflection camera has a separate fog-free environment")
	check(not renderer._foliage_pass.water_reflection_pass.camera.environment.volumetric_fog_enabled,
		"reflected paint is not fogged twice")
	renderer.volumetric_lighting = true
	renderer.scale = Vector2.ONE * 0.05
	for i in range(3): await process_frame
	check(renderer.overview_active, "wide views use the landscape overview")
	check(renderer._foliage_pass.water_reflection_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"wide views suspend reflection rendering")
	deadline = Time.get_ticks_msec() + 30000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"completed wide-view handoff suspends native fog and cloud rendering")
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({
		"renderer":RenderingServer.get_current_rendering_method(),"failures":failures,"cloud_phase":phase,
		"static_pixels":static_pixels,"native_cell": WorldTypes.CELL_PIXELS,"tree_side":40,"source_artwork_changed":false,
		"overview_suspends_3d":renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"geometry_rebuilds":renderer.meshes_built-builds,"atmosphere":air.report()},"\t")+"\n")
	print("ATMOSPHERE_RESULT: ","PASS" if failures == 0 else "FAIL", "; failures=",failures)
	quit(0 if failures == 0 else 1)
