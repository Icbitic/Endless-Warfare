extends SceneTree

const PropCatalogueReference = preload("res://tests/support/prop_catalog_reference.gd")

# Compare the production batched path with the retained original instance path
# under identical clocks, cameras and lighting. Both use the same source assets.
var renderer: WorldRenderer
var view: SubViewport
var failures = 0
var records = []
var directory = "res://builds/validation/lightloom_receiver_cache_test"

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("RECEIVER_CACHE: " + message)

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

func _check_dormant_receivers() -> Dictionary:
	var pass_view = renderer._foliage_pass
	var cache = pass_view.receiver_cache
	renderer.set_process(false)
	var hidden = {}
	var visible = []
	# Explicitly suspend one half of the real GPU chunks, retaining buffers,
	# materials and receiver textures. This also covers their eventual return.
	for coords in pass_view.chunks:
		var chunk: Dictionary = pass_view.chunks[coords]
		if not chunk.node.visible or chunk.receiver_cache == null: continue
		if hidden.size() <= visible.size():
			hidden[coords] = {"direction":chunk.receiver_cache.submitted_direction,"revision":chunk.parameter_revision,"id":chunk.node.get_instance_id()}
			pass_view.set_chunk_visible(coords,false)
		else: visible.append(coords)
	check(not hidden.is_empty() and not visible.is_empty(),"dormancy test has both retained and contributing receivers")
	var before = cache.dispatches
	var expected = cache.entries.filter(func(entry): return entry.contributing).size()
	var angle = atan2(-0.6247321884580126,-0.4477818181449521)+deg_to_rad(45.0)
	var light = Vector3(cos(angle)*cos(deg_to_rad(39.8)),sin(deg_to_rad(39.8)),sin(angle)*cos(deg_to_rad(39.8)))
	pass_view.set_light_direction(light)
	pass_view.set_parameter("wind_strength",0.37)
	for frame in range(6):
		await process_frame
		RenderingServer.force_draw(false)
	var dispatches = cache.dispatches-before
	check(dispatches == expected,"only current contributors recompute receiving during sun changes")
	for coords in hidden:
		var chunk: Dictionary = pass_view.chunks[coords]
		check(chunk.receiver_cache.submitted_direction == hidden[coords].direction and chunk.parameter_revision == hidden[coords].revision,"hidden chunks defer receiving and material updates")
		pass_view.set_chunk_visible(coords,true)
		check(chunk.node.get_instance_id() == hidden[coords].id,"reactivation reuses the exact retained GPU object")
		check(is_equal_approx(chunk.terrain_material.get_shader_parameter("wind_strength"),0.37),"reactivation reconciles the latest deferred uniforms")
	for frame in range(6):
		await process_frame
		RenderingServer.force_draw(false)
	for coords in hidden:
		check(pass_view.chunks[coords].receiver_cache.ready and pass_view.chunks[coords].receiver_cache.submitted_direction.is_equal_approx(light),"reactivation reconciles the latest sun without rebuilding geometry")
	var resumed = view.get_texture().get_image()
	pass_view.set_parameter("lightloom_cached_receiving",false)
	for frame in range(6):
		await process_frame
		RenderingServer.force_draw(false)
	var exact = view.get_texture().get_image()
	var difference = compare(resumed,exact)
	check(difference.over_3_fraction < 0.001 and difference.mean_rgb_error < 0.05,"resumed lighting matches the original live receiving shader")
	pass_view.set_parameter("lightloom_cached_receiving",true)
	renderer.set_process(true)
	await capture()
	return {"hidden_chunks":hidden.size(),"contributing_receivers":expected,"sun_update_dispatches":dispatches,"return_comparison":difference}

func _check_regional_receivers() -> Array:
	var report = []
	renderer.environment.enabled = false
	renderer.cloud_shadows = false
	renderer.volumetric_lighting = false
	for latitude in [8.0,55.0,61.0]:
		var world: WorldData = IslandFixture.create_biome(99,latitude).world
		renderer.bind_world(world)
		renderer.set_weather("clear",0.0)
		var zoom = float(view.size.x)/(80.0*8.0)
		renderer.scale = Vector2.ONE*zoom
		renderer.position = Vector2(view.size)*0.5-Vector2(177,201)*8.0*zoom
		renderer.sun_color = Color.WHITE
		renderer.sun_energy = 1.0
		renderer.ambient_fill = 1.0
		renderer.set_animation_time(0.0)
		for angle in [Vector2(0.0,74.0),Vector2(135.0,18.0)]:
			var azimuth = deg_to_rad(angle.x)
			var elevation = deg_to_rad(angle.y)
			renderer._foliage_pass.set_light_direction(Vector3(cos(azimuth)*cos(elevation),sin(elevation),sin(azimuth)*cos(elevation)))
			renderer.set_presentation_parameter("lightloom_cached_receiving",false)
			var live = await capture()
			renderer.set_presentation_parameter("lightloom_cached_receiving",true)
			var cached = await capture()
			var difference = compare(live,cached)
			difference.latitude = latitude
			difference.azimuth = angle.x
			difference.elevation = angle.y
			check(difference.over_3_fraction < 0.001 and difference.mean_rgb_error < 0.05,"native rectangular biome cache preserves live receiving")
			var cache = renderer._foliage_pass.receiver_cache
			check(cache._variant_sizes.any(func(size): return size.x != size.y),"cache includes rectangular native variants")
			check(cache._variant_count == renderer._visuals.mesh_objects.lightloom_entries.size()+renderer._visuals.mesh_objects.detail_lightloom_entries.size(),"all native source resolutions have cached receiving metadata")
			check(cache.pending == 0 and cache.entries.any(func(entry): return entry.max_size.x != 40 or entry.max_size.y != 40),"non-40px roots receive actual completed GPU fields")
			report.append(difference)
			var name = "region-%d-%d" % [int(latitude),int(angle.y)]
			live.save_png(directory.path_join(name+"-live.png"))
			cached.save_png(directory.path_join(name+"-cached.png"))
			print("RECEIVER_REGIONAL_POSE ",JSON.stringify(difference))
	return report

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
	var world: WorldData = IslandFixture.survey().world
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
		["dim",60,Vector2i(177,201),215.0,39.8,"ffbb88",0.1,0.3,false,0.0]]
	for pose in poses:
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
		var before = await capture()
		renderer.set_presentation_parameter("lightloom_cached_receiving",true)
		var after = await capture()
		var result = compare(before, after)
		result.name = pose[0]
		records.append(result)
		check(result.over_3_fraction < 0.001 and result.mean_rgb_error < 0.05,
			"negligible visual difference at " + pose[0])
		before.save_png(directory.path_join(pose[0] + "-before.png"))
		after.save_png(directory.path_join(pose[0] + "-after.png"))
		print("RECEIVER_CACHE_POSE ", JSON.stringify(result))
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
	check(cache.supported and not cache.entries.is_empty() and cache.pending == 0, "GPU receiving cache is active and complete")
	check(cache.dispatches >= cache.entries.size(), "every resident receiving field is actually computed")
	var dormant_report = await _check_dormant_receivers()
	var regional_report = await _check_regional_receivers()
	check(world.snapshot() == snapshot, "receiving cache never changes world cells or placement")
	var report = {"failures": failures, "renderer": RenderingServer.get_current_rendering_method(),
		"simple_variants": library.prop_batch.sources.size(), "artwork_exact": exact_art,
		"native_cell": WorldTypes.CELL_PIXELS, "adult_tree_side": 40, "gpu_cache":cache.supported, "cache_entries":cache.entries.size(), "dispatches":cache.dispatches, "dormancy":dormant_report,"regional":regional_report,"records": records}
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("RECEIVER_CACHE_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", failures)
	quit(0 if failures == 0 else 1)
