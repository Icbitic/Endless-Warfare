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
	renderer.set_presentation_parameter("environment_debug", debug)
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

func check_weather_transition(cached: bool, seconds: float) -> void:
	# At a fixed instant, a denser sky may gain cloud footprints but must not
	# drag existing ones backwards along the wind path, even after a wrap.
	renderer.set_presentation_parameter("cloud_cached_deformation", cached)
	renderer.set_presentation_parameter("cloud_cover_reserve", 1.0)
	renderer.set_presentation_parameter("cloud_cover_softness", 0.28)
	var previous = PackedByteArray()
	var gained = 0
	var lost = 0
	for step in range(1, 10):
		renderer.set_presentation_parameter("cloud_coverage", step * 0.1)
		var current = (await capture(seconds, 5)).get_data()
		if not previous.is_empty():
			for i in range(0, current.size(), 4):
				gained += int(current[i] > previous[i])
				lost += int(current[i] < previous[i])
		previous = current
	print("CLOUD_COVER cached=", cached, " gained=", gained, " lost=", lost)
	check(gained > 500 and lost == 0, "increasing cover keeps cloud positions (cached %s, gained %d, lost %d)" % [cached, gained, lost])
	renderer.set_presentation_parameter("cloud_cover_softness", 0.0)
	renderer.set_presentation_parameter("cloud_cover_reserve", 0.0)
	renderer.set_presentation_parameter("cloud_cached_deformation", false)
	renderer.set_presentation_parameter("cloud_coverage", renderer.cloud_coverage)

# Move the sun through the old low-angle clamp. A small step in altitude
# should move the projected cloud a small fraction of its height.
func check_sunrise() -> void:
	var sky = renderer._foliage_pass
	var previous = Vector2.ZERO
	var biggest = 0.0
	for i in range(35, 151):
		var angle = deg_to_rad(i * 0.1)
		var direction = Vector3(cos(angle), sin(angle), 0.0)
		renderer.set_solar_direction(direction)
		check(sky.sun_direction().is_equal_approx(direction), "cloud projection preserves the real sun")
		var slope: Vector2 = sky.clouds.material.get_shader_parameter("cloud_sun_slope")
		if i > 35: biggest = maxf(biggest, slope.distance_to(previous))
		previous = slope
	check(biggest < 0.03 and biggest > 0.001, "cloud shadows cross sunrise continuously")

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
	var submitted = 0
	var total = 0
	for field in layer.fields.values():
		for family in range(field.get_child_count()):
			var batch: MultiMeshInstance3D = field.get_child(family)
			check(batch.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "clouds only draw into their ground-shade viewport")
			check(batch.multimesh.mesh == layer.instances[family].mesh, "sky fields share the family's mesh")
			submitted += batch.multimesh.visible_instance_count
			total += layer.instances[family].instance_count
	check(submitted < total, "sky batches submit only clouds that could shade the camera")
	print("CLOUD_SUBMISSION roots=", submitted, "/", total)
	# The cloud mask belongs to its own viewport and survives disabling the
	# tree and object shadow map.
	renderer.cloud_shadows = true
	var with_sun_map = await capture(0.0, 5)
	renderer._foliage_pass.sun.shadow_enabled = false
	check(with_sun_map.get_data() == (await capture(0.0, 5)).get_data(), "cloud shade is independent of the directional shadow map")
	renderer._foliage_pass.sun.shadow_enabled = true
	renderer.cloud_shadows = false
	var clear = await capture(0.0)
	clear.save_png(directory.path_join("clear.png"))
	renderer.cloud_shadows = true
	var first = await capture(0.0)
	first.save_png(directory.path_join("clouds-0.png"))
	var compact_batches = {}
	for field in layer.fields.values():
		for family in range(field.get_child_count()):
			var batch: MultiMeshInstance3D = field.get_child(family)
			compact_batches[batch] = batch.multimesh
			batch.multimesh = layer.instances[family]
	RenderingServer.force_draw(false)
	var all_roots = viewport.get_texture().get_image()
	all_roots.convert(Image.FORMAT_RGBA8)
	check(first.get_data() == all_roots.get_data(), "culling cloud roots preserves the visible shade exactly")
	for batch in compact_batches: batch.multimesh = compact_batches[batch]
	var density_mask = layer.get_texture().get_image()
	var densities = {}
	for y in range(density_mask.get_height()):
		for x in range(density_mask.get_width()):
			var pixel = density_mask.get_pixel(x, y)
			var thickness = pixel.r - pixel.g
			if thickness > 0.0: densities[roundi(thickness * 1024.0)] = true
	check(densities.size() > 20, "clouds contain a continuous range of optical depths")
	renderer.sun_energy = 0.0
	var diffuse_only = await capture(0.0)
	renderer.cloud_shadows = false
	check(diffuse_only.get_data() == (await capture(0.0)).get_data(), "clouds leave diffuse-only lighting unchanged")
	renderer.sun_energy = 1.0
	renderer.cloud_shadows = true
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
	renderer.set_presentation_parameter("cloud_direction", Vector2.ZERO)
	var shape = await capture(0.0, 5)
	var evolved = await capture(64.0, 5)
	shape.save_png(directory.path_join("cloud-shape-0.png"))
	evolved.save_png(directory.path_join("cloud-shape-64.png"))
	var shape_changes = changes(shape, evolved, pixels)
	check(shape_changes > 100, "cloud puffs evolve coherently even when translation is isolated")
	renderer.set_presentation_parameter("cloud_direction", renderer.cloud_direction.normalized())
	renderer.cloud_speed = 16.0
	var drift = await capture(0.0, 5)
	var adjacent = changes(drift, await capture(0.05, 5), pixels)
	check(adjacent > 0 and adjacent < 5000, "cloud motion uses continuous time while retaining native pixel edges")
	print("CLOUD_EVOLUTION changed_shape_pixels=", shape_changes, "; adjacent_frame_pixels=", adjacent)
	renderer.cloud_speed = 2.5
	# Cloud colour can darken lit sand and object shadows alike. Its motion
	# leaves the actual directional shadow coverage unchanged.
	renderer.procedural_grass = false
	renderer.cloud_shadows = false
	var object_mask = await capture(0.0, 1)
	renderer.cloud_shadows = true
	check(object_mask.get_data() == (await capture(0.0, 1)).get_data(), "clouds do not enter the object shadow buffer")
	var cloud_mask = await capture(0.0, 5)
	cloud_mask.save_png(directory.path_join("cloud-shadow-map.png"))
	var shaded = 0
	for y in range(56, 488):
		for x in range(56, 488):
			shaded += int(cloud_mask.get_pixel(x, y).r > 0.99)
	check(shaded > 500 and shaded < 150000, "the cloud mask leaves both sunny and shaded areas")
	renderer.set_animation_time(0.0)
	renderer.set_presentation_parameter("environment_debug", 5)
	await preload("res://tests/support/native_capture.gd").settle(self, renderer)
	var mask = await capture(0.0, 5)
	renderer.position += Vector2(13, 7)
	await preload("res://tests/support/native_capture.gd").settle(self, renderer)
	var pan_differences = changes(mask, await capture(0.0, 5), cell_rect(6, 6, 48, 48), Vector2i(13, 7))
	print("CLOUD_PAN differing_edge_pixels=", pan_differences)
	check(pan_differences < 800, "cloud shadows stay in world space while the camera moves")
	renderer.position = Vector2(16, 16)
	await settle()
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272, 272) - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
		await settle()
		var zoomed = await capture(4.0, 5)
		renderer.refresh()
		await settle()
		check(zoomed.get_data() == (await capture(4.0, 5)).get_data(), "fractional zoom and rebuilds retain cloud shadow coverage")
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	await settle()
	var sun_before = await capture(0.0, 5)
	renderer.sun_slope = Vector2(0.7, -0.8)
	check(changes(sun_before, await capture(0.0, 5), pixels) > 500, "cloud silhouettes follow a changed sun direction")
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer.cloud_height = 96
	check(changes(sun_before, await capture(0.0, 5), pixels) > 500, "cloud altitude changes the actual projected shadow")
	renderer.cloud_height = 64
	renderer.cloud_speed = 0.0
	check((await capture(0.0)).get_data() == (await capture(16.0)).get_data(), "zero speed freezes cloud motion and shape")
	renderer.cloud_speed = 2.5
	renderer.environmental_animation = false
	check((await capture(0.0, 5)).get_data() == (await capture(16.0, 5)).get_data(), "animation toggle freezes cloud geometry")
	renderer.environmental_animation = true
	# Compare actual cloud disable and zero coverage at the same camera and
	# solar settings, after the preceding zoom and lighting checks.
	renderer.cloud_shadows = false
	var unclouded = await capture(0.0)
	renderer.cloud_shadows = true
	renderer.cloud_coverage = 0.0
	await preload("res://tests/support/native_capture.gd").settle(self, renderer)
	check(unclouded.get_data() == (await capture(0.0)).get_data(), "zero coverage matches the unclouded view exactly")
	renderer.cloud_coverage = 1.0
	await check_weather_transition(false, 105.183)
	await check_weather_transition(true, 785.0)
	var original = await capture(0.0, 5)
	layer.bind_seed(30)
	check(changes(original, await capture(0.0, 5), pixels) > 500, "different world seeds produce different cloud geometry")
	layer.bind_seed(29)
	check(original.get_data() == (await capture(0.0, 5)).get_data(), "the same seed restores cloud geometry exactly")
	check(layer.fields.size() <= 4, "only nearby sky fields are retained")
	check_sunrise()
	print("CLOUD_RESULT: ", "PASS" if failures == 0 else "FAIL", "; ", directory)
	quit(0 if failures == 0 else 1)
