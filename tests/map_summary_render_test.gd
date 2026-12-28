extends SceneTree

var view: SubViewport
var renderer: WorldRenderer
var directory = "res://builds/validation/map_summary_render_test"
var failures = 0
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("MAP_SUMMARY_RENDER: "+message)
func _initialize() -> void:
	call_deferred("_run")
func settle() -> void:
	var deadline = Time.get_ticks_msec()+90000
	while not renderer.is_idle() and Time.get_ticks_msec()<deadline: await process_frame
	check(renderer.is_idle(),"Overview settles with authoritative map data")
	for index in range(5):
		await process_frame
		await RenderingServer.frame_post_draw
func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	var profile = TerrainGenerationProfile.new()
	var home: Dictionary = DomainAtlas.new(12345,profile).candidates()[0]
	var center = Vector2i(home.center[0],home.center[1])
	var source = OceanTerrain.generate_chunk(WorldData.chunk_at(center),12345,profile,ContentCatalog.built_in())
	var world = WorldData.new(0,12345)
	world.generation_info = {"profile":profile.snapshot(),"streaming":ProceduralTerrain.descriptor()}
	view = SubViewport.new()
	view.size = Vector2i(640,400)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.scale = Vector2.ONE * 640.0/(1000.0*8.0)
	renderer.position = Vector2(view.size)*0.5
	renderer.set_origin(center)
	renderer.bind_world(world)
	renderer._update_visible_chunks()
	await settle()
	var before = view.get_texture().get_image()
	before.save_png(directory.path_join("before.png"))
	var records = PackedInt32Array()
	for y in range(center.y-4,center.y+4):
		for x in range(center.x-4,center.x+4): records.append_array(PackedInt32Array([x,y,2,WorldTypes.Tile.CLEAN_FLOOR]))
	world.map_summary.install(Rect2i(center-Vector2i.ONE*512,Vector2i.ONE*1024),records,"server-snapshot")
	world.revision += 1
	world.install_chunk(WorldData.chunk_at(center),source)
	world.unload_chunk(WorldData.chunk_at(center))
	check(world.chunks.is_empty(),"The edited chunk is evicted before rendering")
	await settle()
	var after = view.get_texture().get_image()
	after.save_png(directory.path_join("after.png"))
	check(before.get_data() != after.get_data(),"Server construction remains visible without a resident chunk")
	check(world.chunks.is_empty(),"Map summaries do not materialize client terrain residency")
	var builds = renderer._overview.builds
	renderer.sun_color = Color("ffd49a")
	renderer.sun_energy = 0.55
	renderer.sun_slope = Vector2(.8,-.2)
	await settle()
	var warm = view.get_texture().get_image()
	warm.save_png(directory.path_join("dynamic-light.png"))
	check(warm.get_data() != after.get_data() and renderer._overview.builds == builds,"Dynamic light updates the authoritative map without rebuilding geography")
	print("MAP_SUMMARY_RENDER_RESULT: ","PASS" if failures == 0 else "FAIL","; evicted edits remain visible; dynamic lighting preserved")
	quit(int(failures > 0))
