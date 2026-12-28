extends SceneTree

const PropCatalogueReference = preload("res://tests/support/prop_catalog_reference.gd")

# Compare the production batched path with the retained original instance path
# under identical clocks, cameras and lighting. Both use the same source assets.
var renderer: WorldRenderer
var view: SubViewport
var failures = 0
var records = []
var directory = "res://builds/validation/island_render_optimization_test"

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ISLAND_OPTIMIZATION: " + message)

func capture() -> Image:
	var deadline = Time.get_ticks_msec() + 90000
	await process_frame
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "chunk workers settle")
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func compare(a: Image, b: Image) -> Dictionary:
	var first = a.get_data()
	var second = b.get_data()
	var changed = 0
	var significant = 0
	var sum = 0
	var largest = 0
	for offset in range(0, first.size(), 4):
		var maximum = 0
		for channel in range(3):
			var delta = absi(first[offset + channel] - second[offset + channel])
			maximum = maxi(maximum, delta)
			sum += delta
		changed += int(maximum > 0)
		significant += int(maximum > 3)
		largest = maxi(largest, maximum)
	var pixels = a.get_width() * a.get_height()
	return {"changed_pixels": changed, "over_3_pixels": significant,
		"over_3_fraction": float(significant) / pixels, "mean_rgb_error": float(sum) / (pixels * 3), "maximum_error": largest}

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(960, 600)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var map = load("res://game_world/Map.tscn").instantiate()
	renderer = map.get_node("Renderer")
	map.remove_child(renderer)
	map.free()
	# The detached renderer retains the map's atmosphere settings.
	view.add_child(renderer)
	renderer.set_presentation_parameter("prop_motion_enabled", false)
	var world: WorldData = IslandFixture.create(99, null, true).world
	var snapshot = world.snapshot()
	renderer.bind_world(world)
	var library: MeshObjectLibrary = renderer._visuals.mesh_objects
	var atlas = library.prop_batch.material.get_shader_parameter("prop_atlas").get_image()
	var exact_art = true
	for index in range(library.prop_batch.sources.size()):
		var art: Image = library.prop_batch.sources[index].art.duplicate()
		art.convert(Image.FORMAT_RGBA8)
		var origin: Vector2i = library.prop_batch.sources[index].origin
		exact_art = exact_art and atlas.get_region(Rect2i(origin, art.get_size())).get_data() == art.get_data()
	check(exact_art and library.prop_batch.sources.size() == PropCatalogueReference.simple_count(), "every declared simple prop variant retains each source pigment and alpha byte")
	var poses = [
		["island-air",200,Vector2i(187,210),215.0,39.8,"ffffff",1.0,1.0,true,48.0],
		["woodland",60,Vector2i(177,201),0.0,39.8,"ffffff",1.0,1.0,false,0.0],
		["meadow-low",45,Vector2i(192,197),90.0,15.0,"ffffff",1.0,1.0,false,0.0],
		["shore",50,Vector2i(152,252),225.0,15.0,"ffffff",1.0,1.0,false,1.25],
		["pond-air",50,Vector2i(217,227),180.0,40.0,"ffffff",1.0,1.0,true,0.0],
		["warm-shore",50,Vector2i(152,252),90.0,18.0,"ffdeac",0.65,1.0,true,0.7],
		["uplight",60,Vector2i(177,201),135.0,-45.0,"ffffff",1.0,1.0,false,0.0],
		["dim",60,Vector2i(177,201),215.0,39.8,"ffbb88",0.1,0.3,false,0.0],
		["wide-air",300,Vector2i(187,210),215.0,39.8,"ffffff",1.0,1.0,true,48.0]]
	for pose in poses:
		view.size = Vector2i(1280,800) if pose[1] >= 250 else Vector2i(960,600)
		var zoom: float = float(view.size.x) / (pose[1] * 8.0)
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * .5 - Vector2(pose[2]) * 8.0 * zoom
		renderer.sun_color = Color.from_string(pose[5], Color.WHITE)
		renderer.sun_energy = pose[6]
		renderer.ambient_fill = pose[7]
		renderer.cloud_shadows = pose[8]
		renderer.volumetric_lighting = pose[8]
		renderer.set_animation_time(pose[9])
		var azimuth = atan2(-0.6247321884580126, -0.4477818181449521) + deg_to_rad(pose[3])
		var elevation = deg_to_rad(pose[4])
		renderer._foliage_pass.set_light_direction(Vector3(cos(azimuth) * cos(elevation), sin(elevation), sin(azimuth) * cos(elevation)))
		renderer.set_presentation_parameter("lightloom_cached_receiving",false)
		renderer.set_presentation_parameter("cloud_cached_deformation",false)
		renderer.set_presentation_parameter("cloud_active_instance_filter",false)
		renderer.set_presentation_parameter("water_fast_paths",false)
		library.prop_batch.analytic_shadows = false
		RenderingServer.environment_set_volumetric_fog_volume_size(128,128)
		RenderingServer.directional_soft_shadow_filter_set_quality(4)
		renderer.refresh()
		var before = await capture()
		renderer.set_presentation_parameter("lightloom_cached_receiving",true)
		renderer.set_presentation_parameter("cloud_cached_deformation",true)
		renderer.set_presentation_parameter("cloud_active_instance_filter",true)
		renderer.set_presentation_parameter("water_fast_paths",true)
		library.prop_batch.analytic_shadows = true
		RenderingServer.environment_set_volumetric_fog_volume_size(64,128)
		RenderingServer.directional_soft_shadow_filter_set_quality(2)
		renderer.refresh()
		var after = await capture()
		var result = compare(before, after)
		result.name = pose[0]
		result.resolution = [view.size.x,view.size.y]
		records.append(result)
		check(result.over_3_fraction < 0.03 and result.mean_rgb_error < 1.0,
			"small visual difference at " + pose[0])
		before.save_png(directory.path_join(pose[0] + "-before.png"))
		after.save_png(directory.path_join(pose[0] + "-after.png"))
		print("ISLAND_OPTIMIZATION_POSE ", JSON.stringify(result))
	var builds = renderer.meshes_built
	var source_id: PackedVector3Array = library.prop_batch.sources[0].visible[Mesh.ARRAY_VERTEX]
	renderer.sun_energy = 1.4
	var brighter = await capture()
	renderer.sun_energy = 0.1
	var dimmer = await capture()
	check(compare(brighter, dimmer).changed_pixels > 1000, "cached receiving keeps dynamic light energy")
	check(renderer.meshes_built == builds, "light changes do not rebuild batched meshes")
	check(source_id == library.prop_batch.sources[0].visible[Mesh.ARRAY_VERTEX], "lighting keeps original pixel geometry")
	var cache = renderer._foliage_pass.receiver_cache
	check(renderer._foliage_pass.clouds.pose_cache.ready,"cloud deformation cache is active")
	check(cache.supported and not cache.entries.is_empty() and cache.pending == 0, "GPU receiving cache is active and complete")
	check(cache.dispatches >= cache.entries.size(), "every resident receiving field is actually computed")
	check(world.snapshot() == snapshot, "receiving cache never changes world cells or placement")
	var report = {"failures": failures, "renderer": RenderingServer.get_current_rendering_method(),
		"simple_variants": library.prop_batch.sources.size(), "artwork_exact": exact_art,
		"native_cell": WorldTypes.CELL_PIXELS, "adult_tree_side": 40, "gpu_cache":cache.supported, "cache_entries":cache.entries.size(), "dispatches":cache.dispatches, "records": records}
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("ISLAND_OPTIMIZATION_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", failures)
	quit(0 if failures == 0 else 1)
