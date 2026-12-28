extends SceneTree

const NativeCapture = preload("res://tests/support/native_capture.gd")
var failures = 0
var directory: String
var renderer: WorldRenderer
var view: SubViewport

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("FINITE_OCEAN: "+message)

func sea(size: int) -> WorldData:
	var world = WorldData.new(size,29)
	world.climate_enabled = false
	world.notifications_enabled = false
	for y in range(size/32):
		for x in range(size/32): world.chunks[Vector2i(x,y)] = WorldChunkData.new()
	return world

func compare(a: Image, b: Image) -> Dictionary:
	var first = a.get_data()
	var second = b.get_data()
	var largest = 0
	var over_one = 0
	var edge_ties = 0
	var unmatched = 0
	for i in range(0,first.size(),4):
		var error = 0
		for channel in range(4): error = maxi(error,absi(first[i+channel]-second[i+channel]))
		largest = maxi(largest,error)
		over_one += int(error > 1)
		if error <= 2: continue
		# A large plane and separate cell quads can choose opposite sides of
		# a shadow texel tie. Permit one native pixel only, never a colour band.
		var x = (i/4)%a.get_width()
		var y = (i/4)/a.get_width()
		var matched = false
		for dy in range(-1,2):
			for dx in range(-1,2):
				if x+dx < 0 or y+dy < 0 or x+dx >= a.get_width() or y+dy >= a.get_height(): continue
				var other = ((y+dy)*a.get_width()+x+dx)*4
				var delta = 0
				for channel in range(4): delta = maxi(delta,absi(first[i+channel]-second[other+channel]))
				matched = matched or delta <= 2
		edge_ties += int(matched)
		unmatched += int(not matched)
	return {"maximum_channel_error":largest,"pixels_over_one":over_one,"edge_tie_pixels":edge_ties,"unmatched_pixels":unmatched}

func capture(world: WorldData, pose: int, name: String) -> Image:
	renderer.bind_world(world)
	renderer.set_weather("snowy" if pose == 4 else ("rain" if pose == 5 else "clear"),0.0)
	renderer.water_effects = pose != 3
	renderer.set_presentation_parameter("geographic_climate",pose == 4)
	renderer.set_presentation_parameter("climate_sea_ice",0.9 if pose == 4 else 0.0)
	renderer.cloud_shadows = pose > 0
	renderer.sun_color = Color("ffcc88") if pose == 2 else Color.WHITE
	renderer.sun_energy = 0.65 if pose == 2 else 1.0
	renderer.sun_slope = Vector2(0.8,-0.5) if pose == 2 else Vector2(-0.7,-0.8)
	check(await NativeCapture.settle(self,renderer,6),"native sea settles")
	var image = view.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png(directory.path_join(name+".png"))
	return image

func _run() -> void:
	directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(768,576)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.overview_enabled = false
	renderer.environment.enabled = false
	renderer.environmental_animation = false
	renderer.procedural_grass = false
	renderer.cloud_coverage = 1.0
	renderer.cloud_scale = 192.0
	renderer.cloud_spacing = 128
	renderer.cloud_height = 128.0
	renderer.volumetric_lighting = false
	renderer.position = Vector2(view.size)*0.5-Vector2(64,36)*8.0
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var finite = sea(64)
	var reference = sea(192)
	var saved = finite.snapshot()
	var records = []
	var mesh_id = renderer._foliage_pass.ocean_backdrop.mesh.get_instance_id()
	var unshadowed: Image
	var shadowed: Image
	for pose in range(6):
		var actual = await capture(finite,pose,"finite-%d"%pose)
		check(renderer._foliage_pass.ocean_backdrop.visible,"finite sea receiver covers exposed background")
		if pose == 0: unshadowed = actual
		if pose == 1: shadowed = actual
		# The reference supplies real water data over the whole viewport. Its
		# ordinary native chunks are an independent boundary-free receiver.
		var expected = await capture(reference,pose,"reference-%d"%pose)
		check(not renderer._foliage_pass.ocean_backdrop.visible,"contained native view needs no backdrop draw")
		var difference = compare(actual,expected)
		difference["case"] = ["clear","clouds","tinted-sun","optics-off","snow-ice","rain"][pose]
		records.append(difference)
		check(difference.unmatched_pixels == 0,"water colour, native ice and cloud shadows agree across the finite map edge")
		check(difference.edge_tie_pixels <= 8,"only isolated shadow texel ties differ, never a shifted image")
		if pose == 0: check(difference.maximum_channel_error <= 2,"unshadowed water retains the same palette without a boundary colour band")
	var left = 0
	var right = 0
	for y in range(64,480):
		for x in range(360,408):
			if unshadowed.get_pixel(x,y).r-shadowed.get_pixel(x,y).r < 0.04: continue
			if x < 384: left += 1
			else: right += 1
	check(left > 100 and right > 100,"a real cloud shadow crosses both sides of the old map boundary")
	# Fractional pan/zoom changes the reused receiver's transform and sampled
	# water phase. The reference still supplies ordinary chunks over the view.
	for camera_pose in [[1.25,Vector2(62.375,55.625)],[0.8,Vector2(72.875,54.25)]]:
		var zoom: float = camera_pose[0]
		renderer.scale = Vector2.ONE*zoom
		renderer.position = Vector2(view.size)*0.5-camera_pose[1]*8.0*zoom
		var actual = await capture(finite,1,"finite-pan-%s"%zoom)
		var expected = await capture(reference,1,"reference-pan-%s"%zoom)
		var difference = compare(actual,expected)
		difference["case"] = "pan-zoom-%s"%zoom
		records.append(difference)
		check(difference.unmatched_pixels == 0,"fractional pan/zoom preserves water phase and shadow continuity")
		check(difference.edge_tie_pixels <= 8,"pan/zoom cannot hide a broader registration shift")
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(view.size)*0.5-Vector2(64,36)*8.0
	var normal = await capture(finite,1,"finite-reveal-normal")
	renderer.set_process(false)
	renderer._foliage_pass.sync_output(0.0,true,true)
	for frame in range(3): RenderingServer.force_draw(false)
	var revealed = view.get_texture().get_image()
	revealed.convert(Image.FORMAT_RGBA8)
	var frontier = compare(normal,revealed)
	check(frontier.pixels_over_one == 0,"ocean beyond the finite map never waits for nonexistent chunks")
	check(finite.snapshot() == saved,"background rendering changes no world cells or objects")
	check(mesh_id == renderer._foliage_pass.ocean_backdrop.mesh.get_instance_id(),"one fixed receiver mesh is reused through camera and world changes")
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"failures":failures,"comparisons":records,"shadow_left":left,"shadow_right":right,"frontier":frontier},"\t"))
	print("FINITE_OCEAN_RESULT: ","PASS" if failures == 0 else "FAIL","; ",JSON.stringify(records),"; shadow=",left,"/",right)
	renderer.queue_free()
	for frame in range(3): await process_frame
	quit(int(failures > 0))
