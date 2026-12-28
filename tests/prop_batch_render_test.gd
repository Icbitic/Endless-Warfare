extends SceneTree

const PropCatalogueReference = preload("res://tests/support/prop_catalog_reference.gd")

# Compare the production batched path with the retained original instance path
# under identical clocks, cameras and lighting. Both use the same source assets.
var renderer: WorldRenderer
var view: SubViewport
const MAX_SIGNIFICANT_FRACTION = 0.002 # At most 0.2% of pixels differ by more than three RGB levels.
var failures = 0
var records = []
var directory = "res://builds/validation/prop_batch_render_test"

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("PROP_BATCH: " + message)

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
	# Until the first chunk is drawn, only the batch should need the
	# weather. The comparisons below also draw the individual versions.
	var leaf = library.presets["detail:fern"].variants[0].parts[0]
	var dormant: ShaderMaterial = library.batches[leaf].material
	var rain = dormant.get_shader_parameter("weather_rain")
	renderer.set_presentation_parameter("weather_rain", 0.625)
	check(dormant.get_shader_parameter("weather_rain") == rain, "unused catalogue materials stay dormant")
	check(library.prop_batch.material.get_shader_parameter("weather_rain") == 0.625, "batched props receive the current rain")
	renderer.set_presentation_parameter("weather_rain", 0.0)
	var atlas = library.prop_batch.material.get_shader_parameter("prop_atlas").get_image()
	var exact_art = true
	for index in range(library.prop_batch.sources.size()):
		var art: Image = library.prop_batch.sources[index].art.duplicate()
		art.convert(Image.FORMAT_RGBA8)
		var vertices: PackedVector3Array = library.prop_batch.sources[index].visible[Mesh.ARRAY_VERTEX]
		var coords = {}
		for vertex in range(0,vertices.size(),4):
			var point = vertices[vertex] * WorldTypes.PIXELS_PER_UNIT
			var up = point.y * cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)) - point.z * sin(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))
			var source = Vector2(point.x + art.get_width()*0.5, art.get_height()-up)
			var pixel = Vector2i(source.floor())
			exact_art = exact_art and source.distance_to(Vector2(pixel) + Vector2.ONE*0.5) < 0.001 and Rect2i(Vector2i.ZERO,art.get_size()).has_point(pixel) and art.get_pixelv(pixel).a == 1.0
			coords[pixel] = true
		exact_art = exact_art and coords.size() == vertices.size()/4
		var origin: Vector2i = library.prop_batch.sources[index].origin
		exact_art = exact_art and atlas.get_region(Rect2i(origin, art.get_size())).get_data() == art.get_data()
	check(exact_art and library.prop_batch.sources.size() == PropCatalogueReference.simple_count(), "every declared simple prop variant retains each source pigment and alpha byte")
	var poses = [
		["island-air",200,Vector2i(187,210),215.0,39.8,"ffffff",1.0,1.0,true,48.0],
		["woodland",60,Vector2i(177,201),0.0,39.8,"ffffff",1.0,1.0,false,0.0],
		["meadow-low",45,Vector2i(192,197),90.0,15.0,"ffffff",1.0,1.0,false,0.0],
		["shore",50,Vector2i(152,252),225.0,15.0,"ffffff",1.0,1.0,false,1.25],
		["frozen-pond",18,Vector2i(217,227),180.0,40.0,"ffffff",1.0,1.0,false,2.6],
		["frozen-shoal",18,Vector2i(153,256),180.0,40.0,"ffffff",1.0,1.0,false,2.6],
		["pond-air",50,Vector2i(217,227),180.0,40.0,"ffffff",1.0,1.0,true,0.0],
		["rain-wide",240,Vector2i(177,201),215.0,39.8,"ffffff",1.0,1.0,true,6.79],
		["snow-meadow",40,Vector2i(192,197),65.0,26.0,"ffffff",1.0,1.0,false,12.42],
		["warm-shore",50,Vector2i(152,252),90.0,18.0,"ffdeac",0.65,1.0,true,0.7],
		["uplight",60,Vector2i(177,201),135.0,-45.0,"ffffff",1.0,1.0,false,0.0],
		["dim",60,Vector2i(177,201),215.0,39.8,"ffbb88",0.1,0.3,false,0.0]]
	for pose in poses:
		renderer.set_presentation_parameter("weather_ice", 1.0 if pose[0].begins_with("frozen-") else 0.0)
		# Compare both paths at the same moving pose as well as at rest.
		renderer.set_presentation_parameter("prop_motion_enabled", pose[0] in ["woodland","shore","warm-shore","rain-wide","snow-meadow"])
		renderer.set_presentation_parameter("weather_rain", 0.8 if pose[0] == "rain-wide" else 0.0)
		renderer.set_presentation_parameter("weather_snow_cover", 0.62 if pose[0] == "snow-meadow" else 0.0)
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
		library.prop_batch.enabled = false
		renderer.refresh()
		var before = await capture()
		library.prop_batch.enabled = true
		renderer.refresh()
		var after = await capture()
		var result = compare(before, after)
		result.name = pose[0]
		records.append(result)
		check(result.over_3_fraction < MAX_SIGNIFICANT_FRACTION and result.mean_rgb_error < 0.05,
			"negligible visual difference at " + pose[0])
		before.save_png(directory.path_join(pose[0] + "-before.png"))
		after.save_png(directory.path_join(pose[0] + "-after.png"))
		print("PROP_BATCH_POSE ", JSON.stringify(result))
	var builds = renderer.meshes_built
	var source_id: PackedVector3Array = library.prop_batch.sources[0].visible[Mesh.ARRAY_VERTEX]
	renderer.sun_energy = 1.4
	var brighter = await capture()
	renderer.sun_energy = 0.1
	var dimmer = await capture()
	check(compare(brighter, dimmer).changed_pixels > 1000, "batched scene keeps dynamic light energy")
	check(renderer.meshes_built == builds, "light changes do not rebuild batched meshes")
	check(source_id == library.prop_batch.sources[0].visible[Mesh.ARRAY_VERTEX], "lighting keeps original pixel geometry")
	check(world.snapshot() == snapshot, "batching never changes world cells or placement")
	await _check_pan_and_cover()
	var report = {"failures": failures, "renderer": RenderingServer.get_current_rendering_method(),
		"simple_variants": library.prop_batch.sources.size(), "artwork_exact": exact_art,
		"native_cell": WorldTypes.CELL_PIXELS, "adult_tree_side": 40, "records": records}
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("PROP_BATCH_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", failures)
	quit(0 if failures == 0 else 1)

func _check_pan_and_cover() -> void:
	# Remove the moving light to compare only the paint. This dry bank has
	# tiny twigs, low plants and a narrow stone shelf against dark water.
	renderer.foliage_lighting = false
	renderer.wind_strength = 0.0
	renderer.cloud_shadows = false
	renderer.volumetric_lighting = false
	renderer.water_effects = false
	renderer.sun_color = Color.WHITE
	renderer.sun_energy = 1.0
	renderer.ambient_fill = 1.0
	renderer.bind_world(IslandFixture.create_biome(99, 25, -40).world)
	renderer.environment.fixed_days = 24.5
	renderer.environment.automatic_weather = false
	renderer.set_weather("clear", 0.0)
	renderer.set_animation_time(72.0)
	view.size = Vector2i(1280, 800)
	for width in [80, 128, 160]:
		var pitch = float(view.size.x) / width
		renderer.scale = Vector2.ONE * pitch / WorldTypes.CELL_SIZE
		renderer.position = Vector2(view.size) * 0.5 - Vector2(154, 201) * pitch
		var left = await capture()
		if width == 80:
			renderer.procedural_grass = false
			var unplanted = await capture()
			check(compare(left, unplanted).maximum_error < 24, "short meadow paint clears small objects and the shore")
			renderer.procedural_grass = true
		var offset = Vector2i(roundi(44 * pitch), 0)
		renderer.position -= Vector2(offset)
		var right = await capture()
		var area = Rect2i(Vector2i.ZERO, view.size - offset).grow(-40)
		var result = compare(left.get_region(Rect2i(area.position + offset, area.size)), right.get_region(area))
		check(result.maximum_error <= 3, "panning retains the lowest painted rows at %d cells" % width)
		print("PROP_PAN width=", width, " max=", result.maximum_error)
