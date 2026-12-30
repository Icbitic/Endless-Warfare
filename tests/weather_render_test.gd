extends SceneTree

var OUT = "res://builds/validation/weather_render_test"
var failures = 0
var checks: Array[Dictionary] = []
var view: SubViewport
var renderer: WorldRenderer

func _initialize() -> void: call_deferred("_run")
func check(value: bool, message: String) -> void:
	checks.append({"passed":value,"check":message})
	if not value:
		failures += 1
		push_error("WEATHER_RENDER: " + message)

func image() -> Image:
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	return view.get_texture().get_image()

func check_particle_grid(field) -> void:
	var batch: MultiMesh = field._view.multimesh
	var origin = Vector2i(900000007, -617)
	var rect = Rect2(-124,-67,720,450)
	field.sync(rect, origin, rect.position, true)
	var position: Vector3 = field.position
	var grid: Vector4i = field.material.get_shader_parameter("drop_grid")
	var count: int = field.instance_count()
	var shift = Vector2i(19, -13)
	rect.position -= Vector2(shift * WorldTypes.CELL_SIZE)
	field.sync(rect, origin + shift, rect.position, true)
	check(field.position.is_equal_approx(position) and grid == field.material.get_shader_parameter("drop_grid")
		and field.instance_count() == count and count > 0, "signed rebase preserves drop sites and coverage at distant islands")
	field.sync(rect.grow(300), origin + shift, rect.position, true)
	check(batch == field._view.multimesh and field.instance_count() > count and field.instance_count() <= field.MAX_DROPS,
		"camera motion reuses one bounded particle batch")
	for ratio in [Vector2.ONE, Vector2(0.625,1.0), Vector2(1.0,0.625)]:
		var prior = 1.0
		var steady = true
		for size in range(1600,2700,8):
			var pan = Vector2(0.75 * size, -0.4 * size)
			field.sync(Rect2(pan,ratio * size),origin,pan,true)
			var fade = float(field.material.get_shader_parameter("distance_fade")) if field.visible else 0.0
			steady = steady and fade <= prior and prior - fade < 0.06
			prior = fade
		check(steady and prior == 0.0 and not field.visible, "opacity fades continuously within the drop budget at aspect " + str(ratio))

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if not args.is_empty(): OUT = args[0]
	Engine.max_fps = 60
	DirAccess.make_dir_recursive_absolute(OUT)
	view = SubViewport.new()
	view.size = Vector2i(768,480)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 768.0
	renderer.cloud_spacing = 128
	renderer.cloud_height = 320.0
	renderer.cloud_speed = 12.0
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var world = IslandFixture.survey().world
	renderer.scale = Vector2.ONE * 1.6
	renderer.position = Vector2(view.size) * 0.5 - Vector2(177,201) * 8.0 * renderer.scale
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(),"production island and lighting workers settle")
	var snapshot = world.snapshot()
	var baseline = await image()
	baseline.save_png(OUT.path_join("clear.png"))
	var builds = renderer.meshes_built
	var paints = []
	for entry in renderer._visuals.mesh_objects.lightloom_entries: paints.append(entry.bundle.manifest.art)
	for mode in ["cloudy","light_rain","rain","snowy","foggy"]:
		renderer.set_weather(mode,0.0)
		var wet = await image()
		wet.save_png(OUT.path_join(mode + ".png"))
		check(wet.get_data() != baseline.get_data(),mode + " visibly changes the native renderer")
		check(wet.get_data() == (await image()).get_data(),mode + " is identical with a frozen clock")
		check(not renderer._foliage_pass.atmosphere.environment.volumetric_fog_enabled,mode + " keeps volumetrics off")
		check(not renderer._foliage_pass.atmosphere.environment.fog_enabled,mode + " does not enable camera-distance fog")
		check((renderer.weather.rain.instance_count() > 0) == (mode in ["light_rain","rain"]),mode + " updates rain in a stationary camera")
		check((renderer.weather.snow.instance_count() > 0) == (mode == "snowy"),mode + " updates snow in a stationary camera")
		if mode == "foggy":
			renderer.weather.haze.visible = false
			var unfogged = await image()
			renderer.weather.haze.visible = true
			var fogged = await image()
			var clear_pixels = 0
			for y in range(fogged.get_height()):
				for x in range(fogged.get_width()):
					clear_pixels += int(fogged.get_pixel(x,y) == unfogged.get_pixel(x,y))
			var area = fogged.get_width() * fogged.get_height()
			check(clear_pixels > area * 0.05 and clear_pixels < area * 0.95,"fog banks leave real clear gaps instead of a constant veil")
	check(renderer.meshes_built == builds,"weather changes do not rebuild terrain, trees or decorations")
	renderer.set_weather("light_rain",0.0)
	var wet0 = await image()
	renderer.set_animation_time(0.25)
	check(wet0.get_data() != (await image()).get_data(),"rain and impacts animate from the shared presentation clock")
	renderer.set_animation_time(0.0)
	check(wet0.get_data() == (await image()).get_data(),"rewinding the clock restores the identical rain frame")
	# Freeze the nonperiodic cloud evolution; foliage and water already close
	# in 240 seconds. This checks the actual particle and impact renderer.
	renderer.cloud_speed = 0.0
	var rain_loop = await image()
	renderer.set_animation_time(240.0)
	check(rain_loop.get_data() == (await image()).get_data(),"rain strokes and surface impacts close exactly over the shared weather loop")
	renderer.set_animation_time(0.0)
	renderer.cloud_speed = 12.0
	renderer.sun_color = Color("ffbb77")
	check(wet0.get_data() != (await image()).get_data(),"weather preserves dynamic sun colour")
	renderer.sun_color = Color.WHITE
	renderer.sun_energy = 0.3
	check(is_equal_approx(renderer._foliage_pass.sun.light_energy,0.3 * 0.62),"weather multiplies the live solar energy")
	renderer.sun_energy = 1.0
	renderer.set_weather("snowy",0.0)
	var snow0 = await image()
	renderer.set_animation_time(0.75)
	check(snow0.get_data() != (await image()).get_data(),"snowflakes drift from the shared presentation clock")
	renderer.set_animation_time(0.0)
	check(snow0.get_data() == (await image()).get_data(),"rewinding the clock restores the identical snow frame")
	renderer.cloud_speed = 0.0
	var snow_loop = await image()
	renderer.set_animation_time(240.0)
	check(snow_loop.get_data() == (await image()).get_data(),"snowfall descent and lateral flutter close exactly over the shared weather loop")
	renderer.set_animation_time(0.0)
	renderer.cloud_speed = 12.0
	var sky = renderer._foliage_pass.clouds
	var previous_pose = sky.pose_cache
	var first_batch = sky.instances[0]
	renderer.set_weather("cloudy",2.0)
	for frame in range(120):
		renderer.weather.advance(1.0/60.0)
		renderer.weather.apply()
		check(sky.pose_cache == previous_pose and sky.instances[0] == first_batch, "weather retains the seeded cloud meshes and poses")
	for preset in ["clear", "snowy", "rain", "foggy", "cloudy"]:
		renderer.set_weather(preset,4.0)
		renderer.weather.advance(0.1)
		renderer.weather.apply()
	check(sky.pose_cache == previous_pose and sky.instances[0] == first_batch, "a rapid pan across weather fronts also reuses the sky")
	renderer.set_weather("clear",0.0)
	check(baseline.get_data() == (await image()).get_data(),"clear restores the exact dry artwork and shadows")
	check(world.snapshot() == snapshot,"weather never edits simulation state")
	check(not renderer.weather.rain.visible and not renderer.weather.snow.visible and not renderer.weather.haze.visible,"inactive precipitation and haze submit no visible geometry")
	renderer.set_weather("light_rain",0.0)
	var rain = renderer.weather.rain
	check_particle_grid(rain)
	rain.sync(Rect2(0,0,80000,50000),Vector2i.ZERO,Vector2.ZERO,false)
	check(not rain.visible and rain.instance_count() == 0,"overview weather disables precipitation geometry")
	check(renderer._foliage_pass.water_reflection_pass.camera.environment != renderer._foliage_pass.atmosphere.environment,"reflections retain their independent fog-free pass")
	renderer.set_weather("clear",0.0)
	renderer.weather.snow.set_amount(0.6)
	renderer.weather.sync_view()
	check(renderer.weather.snow.instance_count() > 0,"direct precipitation activation is admitted even when the preset is clear")
	check_particle_grid(renderer.weather.snow)
	renderer.weather.snow.set_amount(0.0)
	renderer.weather.sync_view()
	check(not renderer.weather.snow.visible,"zero particle amount immediately suspends the retained batch")
	var remaining_paints = []
	for entry in renderer._visuals.mesh_objects.lightloom_entries: remaining_paints.append(entry.bundle.manifest.art)
	check(paints == remaining_paints and WorldTypes.CELL_PIXELS == 16,"all six weather modes use the same painted Grove sources at 16px per cell")
	FileAccess.open(OUT.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"passed":failures == 0,"checks":checks,"renderer":RenderingServer.get_current_rendering_method()},"\t"))
	print("WEATHER_RENDER ","PASS" if failures == 0 else "FAIL"," ",checks.size())
	quit(0 if failures == 0 else 1)
