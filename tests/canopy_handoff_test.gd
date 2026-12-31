extends SceneTree

const Capture = preload("res://tests/support/native_capture.gd")

var failures = 0
var directory = "res://builds/validation/canopy_handoff_test"
var view: SubViewport
var renderer: WorldRenderer

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("CANOPY_HANDOFF: " + message)

func capture(name: String) -> Image:
	for i in range(3):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.save_png(directory.path_join(name+".png"))
	return image

func settle() -> void:
	var deadline = Time.get_ticks_msec()+45000
	while not renderer.is_idle() and Time.get_ticks_msec()<deadline: await process_frame
	check(renderer.is_idle(),"native view settles")

# The source and all outputs use the same world-space patch. The camera
# moves by whole screen pixels while crossing each native raster step.
func _canopy_levels() -> Array:
	var focus := Vector2(176.5,120.5)
	view.size = Vector2i(1280,800)
	renderer.environment.automatic_weather = false
	renderer.environment.fixed_days = 32.58
	var wood: WorldData = IslandFixture.create_biome(18,8.0,0.0,null,false).world
	var trees = 0
	for y in range(-8,8):
		for x in range(-16,16):
			if wood.get_cell(int(focus.x)+x, int(focus.y)+y, WorldTypes.Layer.PLANT) == WorldTypes.Tile.TREE: trees += 1
	check(trees > 100, "the brightness crop contains a full stand of painted trees")
	renderer.bind_world(wood)
	renderer.set_weather("clear",0.0)
	var levels: Array[float] = []
	for pitch: float in [16.0,13.5,13.25,9.25,9.0,8.125,7.875,6.5,6.25,5.375]:
		var pan := Vector2(8,0) if levels.size() % 2 == 1 else Vector2.ZERO
		renderer.scale = Vector2.ONE * (pitch / WorldTypes.CELL_SIZE)
		renderer.position = Vector2(view.size)*0.5 - (focus + pan)*pitch
		await process_frame
		check(await Capture.settle(self,renderer,3),"registered woodland view settles")
		var image := view.get_texture().get_image()
		var half_size := Vector2i(Vector2(16,8)*pitch)
		var centre := view.size/2 - Vector2i(pan*pitch)
		var patch := Rect2i(centre - half_size,half_size*2)
		var total := 0.0
		for y in range(patch.position.y,patch.end.y):
			for x in range(patch.position.x,patch.end.x):
				total += image.get_pixel(x,y).get_luminance()
		levels.append(255.0*total/patch.get_area())
	check(levels.min() > 60.0 and levels.max() < 160.0,"canopy sample has daylight pigment")
	check(levels.max()-levels.min() < 1.5,"zooming and panning keep canopy brightness within 1.5 display levels")
	return levels

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(1600,1000)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	var width = 393.63
	var zoom = view.size.x/(width*WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE*zoom
	renderer.position = Vector2(view.size)*0.5-Vector2(177,201)*WorldTypes.CELL_SIZE*zoom
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(IslandFixture.survey().world)
	await settle()
	check(renderer.overview_weight==1.0,"comparison runs at full chart weight")
	var after = await capture("chart")
	var builds = renderer._overview.builds
	check(not renderer._foliage_pass.visible,"the chart stands alone at wide zoom")
	renderer.sun_slope = Vector2(0.7,0.8)
	renderer.sun_color = Color("ffd09b")
	renderer.sun_energy = 0.65
	await settle()
	var warm = await capture("warm-opposite-sun")
	check(warm.get_data()!=after.get_data(),"chart responds to live sun colour and direction")
	check(renderer._overview.builds==builds,"lighting changes do not rebuild geography")
	renderer.sun_energy = 0.0
	renderer.ambient_fill = 0.0
	await settle()
	var dark = await capture("no-light")
	check(dark.get_pixel(800,500).r<0.01,"canopy obeys zero sun and ambient")
	var levels = await _canopy_levels()
	var report = {"failures":failures,"canopy_luma":levels,"width":width}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("CANOPY_HANDOFF_RESULT: ","PASS" if failures==0 else "FAIL"," ",JSON.stringify(report))
	quit(int(failures>0))
