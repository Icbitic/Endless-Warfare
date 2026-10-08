extends SceneTree

const MUD = Color8(108, 79, 64)
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("MUD_RENDER: " + message)

func settle() -> void:
	await process_frame
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "terrain streaming settles")

func capture() -> Image:
	await process_frame
	RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Mud pixel checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://mud-pixels"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 48.0
	renderer.cloud_height = 64.0
	renderer.cloud_speed = 2.5
	renderer.position = Vector2(16, 16)
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.environmental_animation = false
	renderer.foliage_lighting = false
	renderer.cloud_shadows = false
	renderer.procedural_grass = false
	viewport.add_child(renderer)
	var registry = ContentRegistry.new()
	var art = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	art.fill(MUD)
	registry.add_asset("fixture/soil.png", art.save_png_to_buffer())
	check(registry.register_tile("fixture", {"id": "fixture:plain", "layer": 0, "visual": {"texture": "soil.png", "region": [0, 0, 8, 8]}}) == OK, "standalone terrain can share the mud colour")
	check(registry.register_tile("fixture", {"id": "fixture:wetland", "layer": 0, "visual": {"base": "core:mud"}}) == OK, "mods can inherit mud treatment")
	check(registry.freeze([], {}) == OK, "fixture registry frozen")
	var world = _fixture(registry)
	renderer.bind_world(world)
	await settle()
	_check_masks()
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	renderer.mud_detail_enabled = false
	var original = await capture()
	renderer.mud_detail_enabled = true
	var detailed = await capture()
	original.save_png(directory.path_join("original.png"))
	detailed.save_png(directory.path_join("detailed.png"))
	var changed = 0
	var outside = 0
	var palette = {}
	var custom = Rect2i(47 * 8 + 16, 37 * 8 + 16, 8, 8)
	for y in range(544):
		for x in range(544):
			var point = Vector2i(x, y)
			if detailed.get_pixelv(point) == original.get_pixelv(point):
				continue
			changed += 1
			outside += int(original.get_pixelv(point) != MUD or custom.has_point(point))
			palette[detailed.get_pixelv(point)] = true
	check(changed > 3000 and palette.size() >= 6 and palette.size() < 40, "open mud has restrained sediment strokes and multi-pixel detail")
	check(outside == 0, "water, banks, sand, grass, roads, floors, farms and custom-colour artwork stay exact")
	check(_differences(original, detailed, Rect2i(16 + 8 * 8, 16 + 24 * 8, 16 * 8, 12 * 8)) > 200, "inherited mod mud receives surface detail")
	renderer._set_environment_parameter("mud_seed", 77.0)
	check(_differences(detailed, await capture(), Rect2i(96, 96, 192, 160)) > 500, "world seed changes the surface field")
	renderer._set_environment_parameter("mud_seed", float(world.world_seed & 65535))
	check(detailed.get_data() == (await capture()).get_data(), "restoring the seed restores exact pixels")
	renderer.foliage_lighting = true
	var lit = await capture()
	renderer.sun_slope = Vector2(0.8, 0.3)
	var other_sun = await capture()
	check(_differences(lit, other_sun, Rect2i(80, 80, 80, 80)) > 20, "clod relief follows the real sun away from any object shadow")
	lit.save_png(directory.path_join("sun-west.png"))
	other_sun.save_png(directory.path_join("sun-east.png"))
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer._set_environment_parameter("environment_debug", 1)
	var shadow = await capture()
	var shaded = 0
	for y in range(24 * 8 + 16, 29 * 8 + 16):
		for x in range(22 * 8 + 16, 29 * 8 + 16):
			shaded += int(shadow.get_pixel(x, y).r > 0.9)
	check(shaded > 10, "tree and fence geometry cast actual shadows onto mud")
	renderer._set_environment_parameter("environment_debug", 0)
	renderer.cloud_shadows = true
	renderer.cloud_coverage = 0.85
	renderer.wind_strength = 0.0
	renderer.environmental_animation = true
	renderer.set_animation_time(0.0)
	var clouds = await capture()
	renderer.set_animation_time(20.0)
	check(_differences(clouds, await capture(), Rect2i(64, 64, 240, 320)) > 1000, "moving cloud shadows cross the detailed surface")
	clouds.save_png(directory.path_join("clouds.png"))
	check(world.snapshot() == saved and renderer.meshes_built == builds and get_node_count() == nodes, "surface and light changes add no simulation state, chunk builds or nodes")
	renderer.foliage_lighting = false
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	renderer.volumetric_foliage = false
	await settle()
	var fallback = await capture()
	check(_differences(detailed, fallback, Rect2i(80, 80, 80, 80)) == 0, "3D and fallback share the exact unlit pixel surface")
	await _check_chunk_seams()
	print("MUD_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; changed_pixels=", changed, "; outside_mud=", outside, "; palette=", palette.size(), "; object_shadow_pixels=", shaded)
	quit(0 if failures == 0 else 1)

func _fixture(registry: ContentRegistry) -> WorldData:
	var world = WorldData.new(64, 12345, registry)
	world.notifications_enabled = false
	for y in range(4, 60):
		for x in range(4, 60):
			var ground = WorldTypes.Tile.MUD if x < 40 else (WorldTypes.Tile.LAND if x < 48 else (WorldTypes.Tile.SAND if x < 54 else WorldTypes.Tile.WET_SAND))
			if x < 24 and y > 24 and y < 36:
				ground = registry.resolve("fixture:wetland")
			world.set_cell(x, y, 0, ground)
	for x in range(8, 44):
		world.set_cell(x, 40, WorldTypes.Layer.PATH, WorldTypes.Tile.MUD_ROAD)
		world.set_cell(x, 44, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
		world.set_cell(x, 48, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
	for x in range(18, 29):
		world.set_cell(x, 23, WorldTypes.Layer.FENCE, WorldTypes.Tile.WOODDEN_FENCE)
	world.set_cell(24, 21, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.set_cell(47, 37, 0, registry.resolve("fixture:plain"))
	world.notifications_enabled = true
	return world

func _check_masks() -> void:
	var visuals = renderer._visuals
	var atlas = visuals.texture.get_image()
	var mask = visuals.terrain_surface_mask.get_image()
	var marked = 0
	var invalid = 0
	for y in range(mask.get_height()):
		for x in range(mask.get_width()):
			if mask.get_pixel(x, y).g > 0.5:
				marked += 1
				invalid += int(atlas.get_pixel(x, y) != MUD)
	var custom = visuals.tile_region(renderer.world.content.resolve("fixture:plain"), 0, 0, Vector2i.ZERO)
	for y in range(int(custom.position.y), int(custom.end.y)):
		for x in range(int(custom.position.x), int(custom.end.x)):
			invalid += int(mask.get_pixel(x, y).g > 0.5)
	check(marked > 1000 and invalid == 0, "packed mask marks only canonical flat mud texels, protecting authored edges and custom art")

func _check_chunk_seams() -> void:
	# A single unpartitioned quad supplies an independent rasterization reference
	# for a uniform muddy field. Only UV interpolation differs from worker chunks.
	var world = WorldData.new(64, 12345)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, 0, WorldTypes.Tile.MUD)
	world.notifications_enabled = true
	renderer.bind_world(world)
	var reference = SubViewport.new()
	reference.size = viewport.size
	reference.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(reference)
	var quad = MeshInstance2D.new()
	quad.texture = renderer._visuals.texture
	quad.material = renderer._atlas_material
	var region = renderer._visuals.terrain_region(15, Vector2i.ZERO, 15)
	var builder = ChunkMeshJob.MeshBuilder.new(renderer._visuals.texture_size)
	builder.quad(Rect2(0, 0, 512, 512), Rect2(region.position, Vector2(512, 512)), Vector4(0, 0, 0, 3), region)
	quad.mesh = renderer._make_mesh(builder.finish())
	reference.add_child(quad)
	for zoom in [1.0, 1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272.3, 272.7) - Vector2(256, 256) * zoom
		quad.scale = renderer.scale
		quad.position = renderer.position
		await settle()
		var actual = await capture()
		var expected = reference.get_texture().get_image()
		var different = 0
		for y in range(544):
			for x in range(544):
				var point = (Vector2(x, y) + Vector2.ONE * 0.5 - renderer.position) / zoom
				if not Rect2(8, 8, 496, 496).has_point(point) or absf(point.x - roundf(point.x)) < 0.0001 or absf(point.y - roundf(point.y)) < 0.0001:
					continue
				different += int(actual.get_pixel(x, y) != expected.get_pixel(x, y))
		check(different == 0, "chunked mud matches an unpartitioned surface at fractional zoom " + str(zoom))
		renderer.refresh()
		await settle()
		check(actual.get_data() == (await capture()).get_data(), "evicted surface rebuilds with identical pixel detail")
	quad.queue_free()
	reference.queue_free()

func _differences(first: Image, second: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count
