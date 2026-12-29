extends SceneTree
const NativeCapture = preload("res://tests/support/native_capture.gd")
var renderer: WorldRenderer
var view: SubViewport
var world: WorldData
var failures = 0
var directory = "res://builds/ruin-roofs-20261021/render"

func _initialize() -> void: call_deferred("run")
func check(value: bool,message: String) -> void:
	if not value:
		failures += 1
		push_error("RUIN_ROOFS_RENDER: "+message)

func capture(name: String,shadows: bool) -> Image:
	renderer._foliage_pass.sun.shadow_enabled = shadows
	for frame in range(6):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png(directory.path_join(name+".png"))
	return image

func run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	Engine.max_fps = 60
	world = WorldData.new(64,99)
	world.notifications_enabled = false
	for y in range(2):
		for x in range(2):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x,y)] = chunk
	var bounds = Rect2i(16,18,30,24)
	var footprint: Dictionary[Vector2i,bool] = {}
	for y in range(bounds.position.y,bounds.end.y):
		for x in range(bounds.position.x,bounds.end.x):
			footprint[Vector2i(x,y)] = true
			# Divided rooms have actual load-bearing spans, unlike an unsupported
			# 30-metre courtyard. Wall loss still opens several collapsed bays.
			if x in [16,23,30,37,45] or y in [18,25,33,41]:
				if x%9 != 0 and y%11 != 0: world.set_cell(x,y,WorldTypes.Layer.WALL,WorldTypes.Tile.WALL)
			else: world.set_cell(x,y,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
	view = SubViewport.new()
	view.size = Vector2i(512,512)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.island_ground_enabled = false
	renderer.procedural_grass = false
	renderer._visuals.mesh_objects.details_enabled = false
	renderer._visuals.mesh_objects.island_details_enabled = false
	renderer.bind_world(world)
	renderer._foliage_pass.set_light_direction(Vector3(-.7,.64,-.8))
	check(await NativeCapture.settle(self,renderer),"baseline settles")
	var baseline_off = await capture("before-no-shadows",false)
	var baseline = await capture("before",true)
	var counts = {"panels":0}
	for pos in footprint:
		if (pos.x+pos.y)%6 != 0:
			world.set_cell(pos.x,pos.y,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_PANEL)
			counts.panels += 1
	check(counts.panels > 0,"fixture produces roof remnants")
	renderer.refresh()
	check(await NativeCapture.settle(self,renderer),"roof batches settle")
	var invisible = await capture("after-no-shadows",false)
	check(invisible.get_data() == baseline_off.get_data(),"roofs have zero visible or baked-shading pixels")
	var shadow = await capture("after",true)
	var shade = 0
	for y in range(120,400):
		for x in range(110,410):
			shade += int(baseline.get_pixel(x,y).g-shadow.get_pixel(x,y).g > .025)
	check(shade > 500,"broken overhead geometry casts substantial native-pixel shadows")
	renderer._foliage_pass.set_light_direction(Vector3(.7,.64,.8))
	var opposite = await capture("opposite",true)
	check(opposite.get_data() != shadow.get_data(),"roof shadows follow the dynamic sun")
	var game_shade = await production_island()
	FileAccess.open(directory.path_join("report.json"),FileAccess.WRITE).store_string(JSON.stringify({"failures":failures,"roof_panels":counts.panels,"room_states":counts,"new_shadow_pixels":shade,"game_shadow_pixels":game_shade,"visible_roof_pixels":0 if invisible.get_data() == baseline_off.get_data() else -1,"dynamic_sun":true},"\t"))
	print("RUIN_ROOFS_RENDER_RESULT: ","PASS" if failures==0 else "FAIL","; new_shadow_pixels=",shade,"; roofs=",counts)
	quit(int(failures>0))

func production_island() -> int:
	var feature = IslandFixture.woodland_ruin()
	check(feature.report.ruins[0].blueprint == "chapel", "review the actual woodland ruin")
	var source: WorldData = feature.world
	var bare = WorldData.new(source.map_size,source.world_seed,source.content)
	bare.generation_info = source.generation_info.duplicate(true)
	for coords: Vector2i in source.chunks:
		var original: WorldChunkData = source.chunks[coords]
		var chunk = WorldChunkData.new()
		chunk.terrain = original.terrain
		chunk.elevation = original.elevation
		chunk.water_bodies = original.water_bodies
		chunk.landform_height = original.landform_height
		for key: Vector3i in original.objects:
			if key.z != WorldTypes.Layer.ROOF: chunk.objects[key] = original.objects[key]
		bare.chunks[coords] = chunk
	view.size = Vector2i(960,600)
	var zoom = float(view.size.x)/(80*8)
	renderer.scale = Vector2.ONE*zoom
	renderer.position = Vector2(view.size)*.5-Vector2(feature.report.ruins[0].bounds.get_center())*8*zoom
	renderer.island_ground_enabled = true
	renderer.procedural_grass = true
	renderer._visuals.mesh_objects.details_enabled = true
	renderer._visuals.mesh_objects.island_details_enabled = true
	renderer.set_animation_time(0.0)
	renderer.set_presentation_parameter("prop_motion_enabled",false)
	renderer.set_presentation_parameter("prop_motion_time",0.0)
	renderer._foliage_pass.set_light_direction(Vector3(-.7,.64,-.8))
	renderer.bind_world(bare)
	check(await NativeCapture.settle(self,renderer),"production baseline settles")
	var before = await capture("game-before",true)
	renderer.bind_world(source)
	check(await NativeCapture.settle(self,renderer),"production roof geometry settles")
	var after = await capture("game-after",true)
	var building: Rect2i = feature.report.ruins[0].bounds
	var top = (Vector2(building.position)*8*zoom+renderer.position).floor()
	var area = Rect2i(top,Vector2(building.size)*8*zoom).intersection(Rect2i(Vector2i.ZERO,view.size))
	var shaded = 0
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x): shaded += int(before.get_pixel(x,y).g-after.get_pixel(x,y).g > .02)
	check(feature.report.roofs.covered_floor_cells >= 40,"the actual game has substantial room covering, excluding wall caps")
	check(shaded >= 1200,"roof shadows are clearly present over the production chapel")
	return shaded
