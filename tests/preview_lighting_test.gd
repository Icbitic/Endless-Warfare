extends "res://tools/preview/world.gd"

# Exercise the real preview request path without a browser or network server.
const NativeCapture = preload("res://tests/support/native_capture.gd")
var failures = 0

func _initialize() -> void: call_deferred("_run_test")

func _process(_delta: float) -> bool: return false

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("PREVIEW_LIGHTING: " + message)

func _run_test() -> void:
	view = SubViewport.new()
	view.size = Vector2i(640,400)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.set_process(false)
	view.add_child(renderer)
	reference = renderer._foliage_pass.sun.global_basis.z.normalized()
	default_island = _island_views(IslandFixture.woodland_ruin())
	var tropical = IslandFixture.create_biome(99,8,0)
	biome_islands["8.00/0.00"] = _island_views(tropical)
	var request = {"scene":"island","camera":"woodland","width":60,
		"climate":true,"latitude":8,"longitude":0,"world_day":24,"world_hour":12,
		"weather":"rain","azimuth":45,"elevation":32,"energy":0.35,
		"colour":"ffd399","ambient":0.4,"time":0.0,"clouds":false}
	_apply_request(request)
	check(await NativeCapture.settle(self,renderer),"initial climate view settles")
	var direction = renderer._foliage_pass.sun_direction()
	var colour = renderer.sun_color
	var energy = renderer.sun_energy
	var ambient = renderer.ambient_fill
	var first = view.get_texture().get_image()
	for step in range(1,11):
		request.time = step*0.1
		_apply_request(request)
		# Check before Node._process too: an intermediate manual write can
		# invalidate shadow/relighting caches even if the final draw recovers.
		check(renderer._foliage_pass.sun_direction().is_equal_approx(direction),"animation request cannot reset geographic sun direction")
		check(renderer.sun_color == colour and is_equal_approx(renderer.sun_energy,energy) and is_equal_approx(renderer.ambient_fill,ambient),"animation request cannot reset geographic radiance")
		await process_frame
		RenderingServer.force_draw(false)
		check(renderer._foliage_pass.sun_direction().is_equal_approx(direction),"geographic sun stays fixed between animation frames")
	check(await NativeCapture.settle(self,renderer),"animated climate view settles")
	var animated = view.get_texture().get_image()
	check(first.get_data() != animated.get_data(),"weather still animates while the sun stays fixed")
	var args = OS.get_cmdline_user_args()
	if not args.is_empty():
		DirAccess.make_dir_recursive_absolute(args[0])
		first.save_png(args[0].path_join("rain-start.png"))
		animated.save_png(args[0].path_join("rain-animated.png"))
	request.world_hour = 9
	_apply_request(request)
	check(not renderer._foliage_pass.sun_direction().is_equal_approx(direction),"changing the selected hour updates the geographic sun immediately")
	var morning = renderer._foliage_pass.sun_direction()
	check(morning.is_equal_approx(renderer.environment.report.solar.direction),"the applied sun matches the climate report")
	request.time = 1.1
	_apply_request(request)
	check(renderer._foliage_pass.sun_direction().is_equal_approx(morning),"the next animated request preserves the new hour")
	request.weather = "snowy"
	request.ice_cover = 0.72
	_apply_request(request)
	check(is_equal_approx(renderer.presentation.climate_sea_ice,0.72),"manual ice changes still reach the climate surface at fixed solar time")
	check(renderer._foliage_pass.sun_direction().is_equal_approx(morning),"weather changes cannot turn the sun")
	request.climate = false
	_apply_request(request)
	var angle = atan2(reference.z,reference.x)+deg_to_rad(45)
	var up = deg_to_rad(32)
	var manual = Vector3(cos(angle)*cos(up),sin(up),sin(angle)*cos(up))
	check(renderer._foliage_pass.sun_direction().is_equal_approx(manual),"manual light controls still apply outside climate mode")
	check(is_equal_approx(renderer.sun_energy,0.35) and renderer.sun_color == Color("ffd399"),"manual radiance still applies outside climate mode")
	await process_frame
	check(renderer._foliage_pass.sun_direction().is_equal_approx(manual),"the inactive climate controller cannot overwrite manual lighting")
	request.climate = true
	_apply_request(request)
	check(renderer._foliage_pass.sun_direction().is_equal_approx(morning),"returning to climate mode immediately restores its sun")
	check(await NativeCapture.settle(self,renderer),"restored climate view settles")
	_check_zoom_focus()
	request.camera = "ruins"
	request.climate = true
	_apply_request(request)
	check(tropical.report.ruins.front().bounds.has_point(renderer.view_center_cell()),"geographic landmark camera frames the generated site")
	request.climate = false
	_apply_request(request)
	check(renderer.view_center_cell() == default_island.landmark,"default landmark camera returns to the woodland cloister")
	print("PREVIEW_LIGHTING_RESULT: ","PASS" if failures == 0 else "FAIL","; animated rain; fixed solar time; hour changes; manual/geographic handoff; fixed-focus zoom")
	quit(0 if failures == 0 else 1)

func _check_zoom_focus() -> void:
	var original = renderer.transform
	var previous_sun = Vector3.ZERO
	for center in [Vector2i(212, 218), Vector2i(224, 192), Vector2i(-32, -64)]:
		var same_place = Vector3.ZERO
		for width in [32.0, 34.7, 38.04, 58.0, 59.5, 61.0, 65.5, 78.77, 80.0, 32.0]:
			var zoom = float(view.size.x) / (width * WorldTypes.CELL_SIZE)
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(view.size) * 0.5 - Vector2(center) * WorldTypes.CELL_SIZE * zoom
			renderer.environment.update(renderer)
			var sun = renderer._foliage_pass.sun_direction()
			if same_place == Vector3.ZERO:
				same_place = sun
				check(sun != previous_sun, "moving to a different latitude updates the sun")
			check(renderer.view_center_cell() == center + renderer.cell_origin, "zoom preserves the focus cell on chunk edges")
			check(sun == same_place, "a stationary sun cannot move because the view expands")
		previous_sun = same_place
	renderer.transform = original
