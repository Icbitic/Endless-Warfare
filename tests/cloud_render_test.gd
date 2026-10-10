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
		push_error("CLOUDS: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "chunk work settles")

func capture(seconds: float, debug: int = 0) -> Image:
	renderer.set_animation_time(seconds)
	renderer._set_environment_parameter("environment_debug", debug)
	await process_frame
	RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func changes(first: Image, second: Image, rect: Rect2i, shift: Vector2i = Vector2i.ZERO) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x + shift.x, y + shift.y))
	return count

func cell_rect(x: int, y: int, width: int, height: int) -> Rect2i:
	return Rect2i(Vector2i(x, y) * 8 + Vector2i(16, 16), Vector2i(width, height) * 8)

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://cloud-pixels"
	DirAccess.make_dir_recursive_absolute(directory)
	var world = WorldData.new(64, 29)
	world.notifications_enabled = false
	for y in range(4, 60):
		for x in range(4, 60):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
			if y in range(8, 24):
				if x in range(6, 22):
					world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
				elif x in range(23, 39):
					world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WATER)
				elif x in range(40, 56):
					world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
	for x in range(6, 56):
		world.set_cell(x, 27, WorldTypes.Layer.PATH, WorldTypes.Tile.DIRT_ROAD)
		world.set_cell(x, 50, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
		if x in range(24, 39):
			world.set_cell(x, 15, WorldTypes.Layer.PATH, WorldTypes.Tile.BRIDGE)
		if x in range(6, 24) or x in range(34, 53):
			world.set_cell(x, 44, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
			world.set_cell(x, 44, WorldTypes.Layer.PLANT, WorldTypes.Tile.YOUNG_CROPS if x < 24 else WorldTypes.Tile.RIPE_CROPS)
	world.set_cell(12, 33, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.set_cell(24, 33, WorldTypes.Layer.PLANT, WorldTypes.Tile.DEAD_TREE)
	world.set_cell(14, 37, WorldTypes.Layer.PLANT, WorldTypes.Tile.BUSH)
	world.set_cell(34, 37, WorldTypes.Layer.PLANT, WorldTypes.Tile.BUSH)
	world.notifications_enabled = true
	var saved = world.snapshot()
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 96.0
	renderer.cloud_height = 64.0
	renderer.cloud_speed = 2.5
	renderer.position = Vector2(16, 16)
	renderer.wind_strength = 0.0
	renderer.water_effects = false # Isolate cloud drift from independent water flow.
	renderer.cloud_coverage = 1.0
	viewport.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	await settle()
	var nodes = get_node_count()
	var builds = renderer.meshes_built
	var pixels = cell_rect(5, 5, 54, 54)
	var layer = renderer._foliage_pass.clouds
	check(not layer.fields.is_empty(), "sky fields cover the visible world")
	for field in layer.fields.values():
		for batch in field.get_children():
			check(batch.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "cloud bodies remain hidden and use actual 3D casting")
			check(batch.multimesh in layer.instances, "sky fields share the family's mesh and instance buffer")
	# Disabling the sun's shadow map removes all cloud effects. This catches
	# fullscreen darkening, receiver noise masks and visible cloud artwork.
	renderer._foliage_pass.sun.shadow_enabled = false
	renderer.cloud_shadows = false
	var no_map = await capture(0.0)
	renderer.cloud_shadows = true
	check(no_map.get_data() == (await capture(0.0)).get_data(), "clouds have no effect without the real directional shadow map")
	renderer._foliage_pass.sun.shadow_enabled = true
	renderer.cloud_shadows = false
	var clear = await capture(0.0)
	clear.save_png(directory.path_join("clear.png"))
	renderer.cloud_shadows = true
	var first = await capture(0.0)
	first.save_png(directory.path_join("clouds-0.png"))
	var surfaces = [
		["floor", cell_rect(8, 10, 12, 12)], ["water", cell_rect(25, 17, 12, 5)],
		["mud", cell_rect(42, 10, 12, 12)], ["road", cell_rect(6, 27, 48, 1)],
		["bridge", cell_rect(25, 15, 12, 1)], ["grass", cell_rect(6, 53, 48, 5)],
		["tree", cell_rect(12, 32, 1, 2)], ["dead tree", cell_rect(24, 32, 1, 2)],
		["bush", cell_rect(13, 35, 3, 4)], ["young crops", cell_rect(6, 44, 18, 1)],
		["ripe crops", cell_rect(34, 44, 19, 1)]]
	var counts = PackedInt32Array()
	counts.resize(surfaces.size())
	# Broad clouds leave long sunny intervals. Sample a whole field of drift
	# rather than requiring every receiver to be shaded in the first minute.
	var sampled_until = 0
	for time in range(0, 1025, 16):
		var frame = await capture(time)
		sampled_until = time
		for i in range(surfaces.size()):
			counts[i] = maxi(counts[i], changes(clear, frame, surfaces[i][1]))
		if time == 16:
			frame.save_png(directory.path_join("clouds-16.png"))
			check(changes(first, frame, pixels) > 500, "clouds drift continuously beyond the foliage's 16-second loop")
		var all_received = true
		for count in counts:
			all_received = all_received and count > 2
		if time >= 16 and all_received:
			break
	print("CLOUD_DRIFT sampled_until_seconds=", sampled_until)
	for i in range(surfaces.size()):
		print("CLOUD_SURFACE ", surfaces[i][0], " changed=", counts[i])
		check(counts[i] > 2, "real cloud shadows cross " + surfaces[i][0])
	check(saved == world.snapshot() and nodes == get_node_count() and builds == renderer.meshes_built, "cloud playback changes no simulation state, nodes or chunk builds")
	check(first.get_data() == (await capture(0.0)).get_data(), "fixed time reproduces the same cloud silhouettes")
	renderer.refresh()
	await settle()
	check(first.get_data() == (await capture(0.0)).get_data(), "terrain rebuilds retain cloud geometry and phase")
	# Silhouette evolution must be real puff motion rather than only rigid drift.
	# A zero direction removes translation without stopping the wind clock.
	renderer._set_environment_parameter("cloud_direction", Vector2.ZERO)
	var shape = await capture(0.0, 1)
	var evolved = await capture(64.0, 1)
	shape.save_png(directory.path_join("cloud-shape-0.png"))
	evolved.save_png(directory.path_join("cloud-shape-64.png"))
	var shape_changes = changes(shape, evolved, pixels)
	check(shape_changes > 100, "cloud puffs evolve coherently even when translation is isolated")
	renderer._set_environment_parameter("cloud_direction", renderer.cloud_direction.normalized())
	renderer.cloud_speed = 16.0
	var drift = await capture(0.0, 1)
	var adjacent = changes(drift, await capture(0.05, 1), pixels)
	check(adjacent > 0 and adjacent < 5000, "cloud motion uses continuous time while retaining native pixel edges")
	print("CLOUD_EVOLUTION changed_shape_pixels=", shape_changes, "; adjacent_frame_pixels=", adjacent)
	renderer.cloud_speed = 2.5
	# Native shadow-map coverage is two pixel tones, shared with other objects.
	renderer.procedural_grass = false
	renderer.cloud_shadows = false
	var ground_clear = await capture(0.0, 1)
	renderer.cloud_shadows = true
	var ground_shadow = await capture(0.0, 1)
	ground_shadow.save_png(directory.path_join("cloud-shadow-map.png"))
	var shadow_pixels = 0
	var tones = {}
	for y in range(96, 176):
		for x in range(80, 168):
			var value = ground_shadow.get_pixel(x, y).r
			tones[roundi(value * 255)] = true
	for y in range(56, 488):
		for x in range(56, 488):
			shadow_pixels += int(ground_shadow.get_pixel(x, y).r > 0.99 and ground_clear.get_pixel(x, y).r < 0.01)
	print("CLOUD_FIELD cloud_shadow_pixels=", shadow_pixels, " floor_tones=", tones.keys())
	check(shadow_pixels > 500 and shadow_pixels < 150000, "cloud silhouettes leave both sunny and shaded areas")
	check(tones.size() <= 2, "cloud shadows retain the same crisp pixel palette as object shadows")
	var lifted = 0
	for time in range(0, 129, 16):
		renderer.procedural_grass = false
		var ground_frame = await capture(time, 1)
		renderer.procedural_grass = true
		var blade_shadow = await capture(time, 1)
		var heights = await capture(time, 2)
		var lit_leaves = 0
		for y in range(248, 424):
			for x in range(56, 480):
				var color = heights.get_pixel(x, y)
				if color.b < 0.99 or color.g > 0.01:
					continue
				var height = roundi(color.r * 16.0)
				if height >= 3 and ground_frame.get_pixel(x, y + height).r > 0.99 and ground_clear.get_pixel(x, y + height).r < 0.01 and blade_shadow.get_pixel(x, y).r < 0.01:
					lit_leaves += 1
		lifted = maxi(lifted, lit_leaves)
		if lifted > 5:
			break
	print("CLOUD_HEIGHT lit_leaves_over_cloud_shadow=", lifted)
	check(lifted > 5, "the same cloud shadow map shades leaves at their actual height")
	var mask = await capture(0.0, 1)
	renderer.position += Vector2(13, 7)
	await settle()
	var pan_differences = changes(mask, await capture(0.0, 1), cell_rect(6, 6, 48, 48), Vector2i(13, 7))
	print("CLOUD_PAN differing_edge_pixels=", pan_differences)
	check(pan_differences < 800, "cloud shadows stay in world space while the camera moves")
	renderer.position = Vector2(16, 16)
	await settle()
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272, 272) - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
		await settle()
		var zoomed = await capture(4.0, 1)
		renderer.refresh()
		await settle()
		check(zoomed.get_data() == (await capture(4.0, 1)).get_data(), "fractional zoom and rebuilds retain cloud shadow coverage")
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	await settle()
	var sun_before = await capture(0.0, 1)
	renderer.sun_slope = Vector2(0.7, -0.8)
	check(changes(sun_before, await capture(0.0, 1), pixels) > 500, "cloud silhouettes follow a changed sun direction")
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer.cloud_height = 96
	check(changes(sun_before, await capture(0.0, 1), pixels) > 500, "cloud altitude changes the actual projected shadow")
	renderer.cloud_height = 64
	renderer.cloud_speed = 0.0
	check((await capture(0.0)).get_data() == (await capture(16.0)).get_data(), "zero speed freezes cloud motion and shape")
	renderer.cloud_speed = 2.5
	renderer.environmental_animation = false
	check((await capture(0.0, 1)).get_data() == (await capture(16.0, 1)).get_data(), "animation toggle freezes cloud geometry")
	renderer.environmental_animation = true
	renderer.cloud_coverage = 0.0
	check(clear.get_data() == (await capture(0.0)).get_data(), "zero coverage restores the original unclouded view exactly")
	renderer.cloud_coverage = 1.0
	var original = await capture(0.0, 1)
	layer.bind_seed(30)
	check(changes(original, await capture(0.0, 1), pixels) > 500, "different world seeds produce different cloud geometry")
	layer.bind_seed(29)
	check(original.get_data() == (await capture(0.0, 1)).get_data(), "the same seed restores cloud geometry exactly")
	check(layer.fields.size() <= 4, "only nearby sky fields are retained")
	print("CLOUD_RESULT: ", "PASS" if failures == 0 else "FAIL", "; ", directory)
	quit(0 if failures == 0 else 1)
