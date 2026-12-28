extends SceneTree

var renderer: WorldRenderer
var view: SubViewport
var directory = "res://builds/validation/lightloom_temporal_budget_test"
var failures = 0

func _initialize() -> void: call_deferred("run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("TEMPORAL_LIGHT: "+message)

func direction(angle: float) -> Vector3:
	var a = atan2(-0.6247321884580126,-0.4477818181449521)+deg_to_rad(angle)
	var e = deg_to_rad(39.8)
	return Vector3(cos(a)*cos(e),sin(e),sin(a)*cos(e))

func capture() -> Image:
	var deadline = Time.get_ticks_msec()+90000
	await process_frame
	while not renderer.is_idle() and Time.get_ticks_msec()<deadline: await process_frame
	check(renderer.is_idle(),"world and shadow receivers settle")
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	return view.get_texture().get_image()

func compare(a: Image, b: Image) -> Dictionary:
	a.convert(Image.FORMAT_RGBA8)
	b.convert(Image.FORMAT_RGBA8)
	var x = a.get_data()
	var y = b.get_data()
	var total = 0
	var significant = 0
	var changed = 0
	for offset in range(0,x.size(),4):
		var maximum = 0
		for channel in range(3):
			var error = absi(x[offset+channel]-y[offset+channel])
			total += error
			maximum = maxi(maximum,error)
		significant += int(maximum>3)
		changed += int(maximum>0)
	return {"mean_rgb_error":float(total)/(a.get_width()*a.get_height()*3),
		"over_3_fraction":float(significant)/(a.get_width()*a.get_height()),"changed_pixels":changed}

func check_daylight_queue() -> void:
	var foliage = renderer._foliage_pass
	var cache = foliage.receiver_cache
	if not cache.supported: return
	var contributors = cache.entries.filter(func(entry): return entry.contributing and entry.ready)
	check(contributors.size() > 1, "the test has multiple ready receivers")
	if contributors.size() <= 1: return
	var hidden = contributors.back()
	# Jump across longitudes. The climate sample arrives before chunk
	# visibility changes, as it does during a WorldRenderer frame.
	var home = hidden.submitted_direction
	var away = direction(77.0)
	foliage.set_light_direction(away)
	cache.set_contributing(hidden, false)
	cache.advance_daylight()
	check(hidden.submitted_direction.is_equal_approx(home), "a departed island keeps its original daylight")
	check(contributors.all(func(entry): return entry == hidden or entry.submitted_direction.is_equal_approx(away)),
		"large solar changes reach every visible tree before drawing")
	foliage.set_light_direction(home)
	cache.set_contributing(hidden, true)
	cache.advance_daylight()
	check(cache._refresh.is_empty() and contributors.all(func(entry): return entry.submitted_direction.is_equal_approx(home)),
		"returning to cached terrain leaves no stale receiver")
	await capture()
	cache.set_contributing(hidden, false)
	var before = cache.dispatches
	var next = direction(225.65)
	foliage.set_light_direction(next)
	check(cache._refresh.size() == contributors.size() - 1, "normal sun steps stage only active trees")
	cache.set_contributing(hidden, true)
	check(hidden.ready and cache.pending == 0, "a brief map gesture reuses the ready field")
	cache.advance_daylight()
	var submitted = contributors.filter(func(entry): return entry.submitted_direction.is_equal_approx(next))
	check(submitted.size() == ceili(float(contributors.size()) / cache.REFRESH_FRAMES),
		"a daylight refresh only submits one frame's budget")
	for frame in range(cache.REFRESH_FRAMES):
		if cache._refresh.is_empty(): break
		await process_frame
	check(cache._refresh.is_empty() and contributors.all(func(entry): return entry.submitted_direction.is_equal_approx(next)),
		"visible and resumed fields converge within the budget")
	var settled = await capture()
	check(cache.dispatches == before + contributors.size(), "one refresh per contributing chunk")
	foliage.set_light_direction(direction(226.3))
	cache.advance_daylight()
	foliage.set_light_direction(next)
	renderer.set_presentation_parameter("lightloom_temporal_budget", false)
	check(cache._refresh.is_empty(), "full-rate lighting takes over an unfinished step")
	var immediate = await capture()
	check(compare(settled, immediate).changed_pixels == 0, "staggered lighting converges to the exact full-rate result")
	renderer.set_presentation_parameter("lightloom_temporal_budget", true)

func run() -> void:
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(960,600)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.volumetric_lighting = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(IslandFixture.survey().world)
	var zoom = 960.0/(60.0*8.0)
	renderer.scale = Vector2.ONE*zoom
	renderer.position = Vector2(view.size)*0.5-Vector2(177,201)*8.0*zoom
	renderer.set_presentation_parameter("lightloom_temporal_budget",true)
	renderer._foliage_pass.set_light_direction(direction(215.1))
	var first = await capture()
	var builds = renderer.meshes_built
	renderer._foliage_pass.set_light_direction(direction(215.5))
	var budgeted = await capture()
	check(renderer._foliage_pass.receiver_cache._submitted_direction.is_equal_approx(direction(215.1)),"subpixel shadow movement is coalesced")
	check(renderer._foliage_pass.sun.global_basis.z.normalized().is_equal_approx(direction(215.5)),"engine sun stays continuous")
	renderer.set_presentation_parameter("lightloom_temporal_budget",false)
	var exact = await capture()
	var difference = compare(budgeted,exact)
	# Discrete pigments can switch a whole connected cluster at a boundary;
	# constrain both the total pigment error and its screen coverage.
	check(difference.mean_rgb_error<0.1 and difference.over_3_fraction<0.015,"subpixel budget remains visually close")
	check(renderer._foliage_pass.receiver_cache._submitted_direction.is_equal_approx(direction(215.5)),"full-rate toggle reconciles the current direction")
	renderer.set_presentation_parameter("lightloom_temporal_budget",true)
	renderer._foliage_pass.set_light_direction(direction(225.0))
	await capture()
	check(renderer._foliage_pass.receiver_cache._submitted_direction.is_equal_approx(direction(225.0)),"a larger sun movement refreshes the shadow field")
	await check_daylight_queue()
	renderer.sun_energy = 0.1
	var dim = await capture()
	check(compare(first,dim).changed_pixels>1000,"strength changes remain live")
	check(renderer.meshes_built==builds,"sunlight does not rebuild geometry")
	budgeted.save_png(directory.path_join("budgeted.png"))
	exact.save_png(directory.path_join("full-rate.png"))
	var report = {"failures":failures,"maximum_direction_step_degrees":0.5,"comparison":difference}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("TEMPORAL_LIGHT_RESULT ",JSON.stringify(report))
	quit(0 if failures==0 else 1)
