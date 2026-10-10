extends SceneTree

const GROUND = [WorldTypes.Tile.WATER, WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]
const CORNERS = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BEACH_RENDER: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "beach streaming settles")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Beach pixel checks require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://beach-pixels"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1048, 1048)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 48.0
	renderer.cloud_height = 64.0
	renderer.cloud_speed = 2.5
	renderer.volumetric_foliage = false
	renderer.environmental_animation = false
	renderer.water_effects = false # Compare the preserved authored atlas.
	renderer.foliage_lighting = false
	renderer.cloud_shadows = false
	renderer.mud_detail_enabled = false # Compare the unchanged authored atlas.
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	# All 625 corners on an odd-sized map, with display quads on chunk seams.
	var world = WorldData.new(129, 42)
	world.notifications_enabled = false
	for index in range(625):
		var pos = Vector2i(3 + (index % 25) * 5, 3 + (index / 25) * 5)
		var value = index
		for bit in range(4):
			var point = pos + CORNERS[bit]
			world.set_cell(point.x, point.y, 0, GROUND[value % 5])
			value /= 5
	world.notifications_enabled = true
	renderer.bind_world(world)
	var reference = _reference(world)
	for zoom in [1.0, 0.75, 1.3, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(8, 8) if zoom == 1.0 else Vector2(524.3, 524.7) - Vector2(32 * 8, 32 * 8) * zoom
		await settle()
		var actual = viewport.get_texture().get_image()
		check(_mismatches(actual, reference, zoom, renderer.position) == 0, "all terrain materials agree with an unpartitioned image at zoom %s" % zoom)
		actual.save_png(directory.path_join("corners-%s.png" % zoom))
	# A beach painted over a four-chunk junction must refresh every clipped half.
	for y in range(30, 35):
		for x in range(30, 35):
			world.set_cell(x, y, 0, WorldTypes.Tile.WET_SAND if y < 32 else WorldTypes.Tile.SAND)
	reference = _reference(world)
	await settle()
	check(_mismatches(viewport.get_texture().get_image(), reference, renderer.scale.x, renderer.position) == 0, "edits across four chunks leave no stale grass or water halves")
	await _check_receivers()
	print("BEACH_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); ", ProjectSettings.globalize_path(directory))
	quit(0 if failures == 0 else 1)

func _reference(world: WorldData) -> Image:
	# Blit the entire half-cell display grid, without worker chunks or UVs.
	var image = Image.create(world.map_size * 8, world.map_size * 8, false, Image.FORMAT_RGBA8)
	var atlas = renderer._visuals.texture.get_image()
	var bounds = Rect2i(Vector2i.ZERO, image.get_size())
	for y in range(-1, world.map_size):
		for x in range(-1, world.map_size):
			var key = renderer._visuals.terrain_key(world.get_cell(x, y, 0), world.get_cell(x + 1, y, 0), world.get_cell(x, y + 1, 0), world.get_cell(x + 1, y + 1, 0))
			var region = renderer._visuals.material_region(key, Vector2i(x, y))
			var rect = Rect2i(x * 8 + 4, y * 8 + 4, 8, 8)
			var clipped = rect.intersection(bounds)
			if clipped.has_area():
				image.blit_rect(atlas, Rect2i(Vector2i(region.position) + clipped.position - rect.position, clipped.size), clipped.position)
	return image

func _mismatches(actual: Image, expected: Image, zoom: float, pan: Vector2) -> int:
	var differences = 0
	for y in range(actual.get_height()):
		for x in range(actual.get_width()):
			var point = (Vector2(x, y) + Vector2.ONE * 0.5 - pan) / zoom
			if point.x < 0 or point.y < 0 or point.x >= expected.get_width() or point.y >= expected.get_height():
				continue
			# Only exact texel boundaries can round in either direction on a GPU.
			if absf(point.x - roundf(point.x)) < 0.0001 or absf(point.y - roundf(point.y)) < 0.0001:
				continue
			differences += int(actual.get_pixel(x, y) != expected.get_pixel(floori(point.x), floori(point.y)))
	print("BEACH_PIXELS: zoom=", zoom, " mismatches=", differences)
	return differences

func _check_receivers() -> void:
	var world = WorldData.new(64, 3)
	for y in range(4, 60):
		for x in range(4, 60):
			world.set_cell(x, y, 0, WorldTypes.Tile.WET_SAND if x < 32 else WorldTypes.Tile.SAND)
	for point in [Vector2i(26, 26), Vector2i(36, 26)]:
		world.set_cell(point.x, point.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	for x in range(25, 41):
		world.set_cell(x, 36, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	renderer.scale = Vector2.ONE * 2.0
	renderer.position = Vector2(12, 12)
	renderer.volumetric_foliage = true
	renderer.foliage_lighting = true
	renderer.environmental_animation = true
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	await settle()
	var before = world.snapshot()
	var builds = renderer.meshes_built
	var bare = await _capture(0)
	var shadows = await _capture(1)
	bare.save_png(directory.path_join("sand-and-object-shadows.png"))
	var shaded = PackedInt32Array([0, 0])
	var grass = 0
	for y in range(27, 39):
		for x in range(8, 54):
			var point = Vector2i(x, y) * 16 + Vector2i(13, 13)
			var pixel = shadows.get_pixelv(point)
			shaded[int(x >= 32)] += int(pixel.r > 0.2 and pixel.g > 0.2 and pixel.b > 0.2)
	for coords in renderer.active_chunks:
		grass += renderer._cache[coords].grass_count
	check(shaded[0] > 0 and shaded[1] > 0, "objects cast shadows onto wet and dry sand")
	check(grass == 0, "pure sandy ground has no meadow blades")
	renderer.cloud_shadows = true
	renderer.cloud_coverage = 0.85
	var first = await _capture(1)
	renderer.set_animation_time(20.0)
	var second = await _capture(1)
	check(first.get_data() != second.get_data(), "moving cloud shadows reach sand")
	check(world.snapshot() == before and renderer.meshes_built == builds, "sand lighting changes no simulation data or chunk builds")
	first.save_png(directory.path_join("sand-cloud-shadows.png"))

func _capture(debug: int) -> Image:
	renderer._set_environment_parameter("environment_debug", debug)
	await process_frame
	RenderingServer.force_draw(false)
	return viewport.get_texture().get_image()
