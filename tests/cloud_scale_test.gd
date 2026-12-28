extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("CLOUD_SCALE: " + message)

func settle() -> void:
	check(await preload("res://tests/support/native_capture.gd").settle(self, renderer), "renderer settles")

func capture(seconds: float) -> Image:
	renderer.set_animation_time(seconds)
	await process_frame
	RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://cloud-scale"
	DirAccess.make_dir_recursive_absolute(directory)
	var world = WorldData.new(0, 29)
	world.climate_enabled = false # Fixed native light isolates sky geometry and rebasing.
	world.notifications_enabled = false
	for y in range(256):
		for x in range(256):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
			world.set_cell(x, y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	viewport = SubViewport.new()
	viewport.size = Vector2i(768, 576)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * 0.5
	renderer.position = Vector2(viewport.size) * 0.5 - Vector2(1024, 1024) * 0.5
	renderer.procedural_grass = false
	renderer.wind_strength = 0.0
	renderer.cloud_coverage = 1.0
	viewport.add_child(renderer)
	renderer.bind_world(world)
	renderer.set_presentation_parameter("environment_debug", 5)
	await settle()
	check(renderer.cloud_scale >= WorldTypes.CELL_SIZE * 128 and renderer.cloud_height >= WorldTypes.CELL_SIZE * 128, "default cloud bodies and altitude span hundreds of terrain cells")
	var layer = renderer._foliage_pass.clouds
	check(layer.period() >= 32768.0, "large clouds have appropriately spaced weather fields")
	check(layer.find_world_3d() != renderer._foliage_pass.viewport.find_world_3d(), "clouds have an independent render world")
	var nodes = get_node_count()
	var builds = renderer.meshes_built
	var saved = world.snapshot()
	var edge_time = -1.0
	var peak = 0
	var native_size = Vector2i(1536, 1152)
	for time in range(0, 2049, 32):
		var image = await capture(time)
		var shaded = 0
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				shaded += int(image.get_pixel(x, y).r > 0.99)
		peak = maxi(peak, shaded)
		if shaded > 10000 and shaded < image.get_width() * image.get_height() - 10000:
			edge_time = time
			image.save_png(directory.path_join("large-cloud-shadow.png"))
			break
	check(edge_time >= 0.0, "high, landscape-scale cloud geometry casts a readable silhouette onto the world")
	if edge_time >= 0.0:
		var first = await capture(edge_time)
		var moved = await capture(edge_time + 30.0)
		check(first.get_data() != moved.get_data(), "large clouds drift over tens of seconds")
		check(get_node_count() == nodes, "cloud playback does not allocate scene nodes")
		renderer.set_presentation_parameter("environment_debug", 0)
		(await capture(edge_time)).save_png(directory.path_join("large-cloud-color.png"))
		renderer.set_presentation_parameter("environment_debug", 5)
		# An integer world-origin change must not alter the actual sky or raster.
		renderer.set_origin(Vector2i(128, 128))
		renderer.position += Vector2(1024, 1024) * renderer.scale
		await settle()
		var rebased = await capture(edge_time)
		check(first.get_data() == rebased.get_data(), "large-cloud pixels survive a floating-origin rebase exactly")
		for size_value in [1024.0, 2048.0, 1900.0]:
			renderer.cloud_scale = size_value
			await settle()
			check(layer.fields.size() <= 4, "cloud size changes retain only nearby shared sky batches")
			for batch in layer.instances:
				check(batch.custom_aabb.position.y < 0.0 and batch.custom_aabb.end.y > 0.0, "streaming bounds contain the ground projection")
		# Compact fixtures are separately tested for reception on every surface.
	check(peak > 10000, "the cloud mask projects high clouds onto the ground")
	check(world.snapshot() == saved and renderer.meshes_built == builds, "weather changes no terrain, edits or mesh builds")
	print("CLOUD_SCALE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; body_cells=", 1536 / WorldTypes.CELL_SIZE, "; altitude_cells=", 2048 / WorldTypes.CELL_SIZE, "; shadow_pixels=", peak, "; sampled_time=", edge_time, "; native_view=", native_size, "; initial_nodes=", nodes)
	quit(0 if failures == 0 else 1)
