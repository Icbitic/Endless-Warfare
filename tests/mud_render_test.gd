extends SceneTree
const NativeCapture = preload("res://tests/support/native_capture.gd")
const RenderFixture = preload("res://tests/support/render_fixture.gd")

const MUD = Color8(115, 87, 59)
const MUD_HIGHLIGHT = Color8(143, 115, 87)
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
	check(await NativeCapture.settle(self, renderer), "native fixture and requested camera settle")

func capture() -> Image:
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func _run() -> void:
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
	var registry = ContentCatalog.new()
	var art = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	art.fill(MUD)
	var world = _fixture(registry)
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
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
	renderer.set_presentation_parameter("mud_seed", 77.0)
	check(_differences(detailed, await capture(), Rect2i(96, 96, 192, 160)) > 500, "world seed changes the surface field")
	renderer.set_presentation_parameter("mud_seed", float(world.world_seed & 65535))
	check(detailed.get_data() == (await capture()).get_data(), "restoring the seed restores exact pixels")
	renderer.foliage_lighting = true
	var lit = await capture()
	renderer.sun_slope = Vector2(0.8, 0.3)
	var other_sun = await capture()
	check(_differences(lit, other_sun, Rect2i(80, 80, 80, 80)) > 20, "clod relief follows the real sun away from any object shadow")
	lit.save_png(directory.path_join("sun-west.png"))
	other_sun.save_png(directory.path_join("sun-east.png"))
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer.set_presentation_parameter("environment_debug", 1)
	var shadow = await capture()
	var shaded = 0
	for y in range(24 * 8 + 16, 29 * 8 + 16):
		for x in range(22 * 8 + 16, 29 * 8 + 16):
			shaded += int(shadow.get_pixel(x, y).r > 0.9)
	check(shaded > 10, "tree and fence geometry cast actual shadows onto mud")
	renderer.set_presentation_parameter("environment_debug", 0)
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
	check(_differences(detailed, await capture(), Rect2i(80, 80, 80, 80)) == 0, "restoring surface settings restores the exact unlit pixels")
	await _check_habitat_cleanup()
	await _check_chunk_seams()
	print("MUD_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; changed_pixels=", changed, "; outside_mud=", outside, "; palette=", palette.size(), "; object_shadow_pixels=", shaded)
	quit(0 if failures == 0 else 1)

func _fixture(registry: ContentCatalog) -> WorldData:
	var world = WorldData.new(64, 12345, registry)
	world.notifications_enabled = false
	for y in range(4, 60):
		for x in range(4, 60):
			var ground = WorldTypes.Tile.MUD if x < 40 else (WorldTypes.Tile.LAND if x < 48 else WorldTypes.Tile.SAND)
			if x < 24 and y > 24 and y < 36:
				ground = WorldTypes.Tile.MUD
			world.set_cell(x, y, 0, ground)
	for x in range(8, 44):
		world.set_cell(x, 40, WorldTypes.Layer.PATH, WorldTypes.Tile.DIRT_ROAD)
		world.set_cell(x, 44, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
		world.set_cell(x, 48, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
	for x in range(18, 29):
		world.set_cell(x, 23, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.set_cell(24, 21, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.notifications_enabled = true
	return world

func _check_masks() -> void:
	var visuals = renderer._visuals
	var atlas = visuals.texture.get_image()
	var mask = visuals.terrain_surface_mask.get_image()
	var marked = 0
	var accents = 0
	var invalid = 0
	for y in range(mask.get_height()):
		for x in range(mask.get_width()):
			if mask.get_pixel(x, y).g > 0.5:
				marked += 1
				invalid += int(atlas.get_pixel(x, y) != MUD)
			elif mask.get_pixel(x, y).g > 0.1:
				accents += 1
				invalid += int(atlas.get_pixel(x, y) != MUD_HIGHLIGHT)
	check(marked > 1000 and invalid == 0, "packed mask marks only canonical flat mud texels, protecting authored edges")
	check(accents > 100 and invalid == 0, "painted mud accents have distinct coverage without claiming banks or overlays")

func _check_habitat_cleanup() -> void:
	var world = WorldData.new(64,12345)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x,y,0,WorldTypes.Tile.MUD if Rect2i(6,6,24,40).has_point(Vector2i(x,y)) else WorldTypes.Tile.LAND)
	world.notifications_enabled = true
	var saved = world.snapshot()
	renderer.bind_world(world)
	renderer.island_ground_enabled = true
	renderer.mud_detail_enabled = false
	await settle()
	var unlit = await capture()
	unlit.save_png(directory.path_join("quiet-habitat.png"))
	var palette = {}
	for colour: Color in IslandGround.PALETTE: palette[colour.to_rgba32()] = true
	var stray = 0
	for y in range(24,520):
		for x in range(24,520):
			stray += int(not palette.has(unlit.get_pixel(x,y).to_rgba32()))
	check(stray == 0,"habitat covers every old mud accent and fill pixel with its own ground palette")
	renderer.mud_detail_enabled = true
	var patterned = await capture()
	patterned.save_png(directory.path_join("habitat-original-pattern.png"))
	var highlights = 0
	var darkened = 0
	var strongest = 0.0
	for y in range(24,520):
		for x in range(24,520):
			var delta = patterned.get_pixel(x,y)-unlit.get_pixel(x,y)
			highlights += int(delta.r > .001 or delta.g > .001 or delta.b > .001)
			darkened += int(minf(delta.r,minf(delta.g,delta.b)) < -.001)
			strongest = maxf(strongest,maxf(delta.r,maxf(delta.g,delta.b)))
	check(highlights > 300 and highlights < 496*496*.08 and darkened > 100,
		"the original mud pattern retains both its bright and shaded native pixels")
	# The canonical muddy surface supplies an independent rendered reference.
	# Subtract each base pigment in linear light, so the test detects any
	# suppression, attenuation or replacement of the original pattern.
	renderer.island_ground_enabled = false
	renderer.mud_detail_enabled = false
	var original_base = await capture()
	renderer.mud_detail_enabled = true
	var original_pattern = await capture()
	var pattern_errors = 0
	var contrast_error = 0.0
	for y in range(80,368):
		for x in range(80,240):
			var actual = patterned.get_pixel(x,y)-unlit.get_pixel(x,y)
			var expected = original_pattern.get_pixel(x,y)-original_base.get_pixel(x,y)
			pattern_errors += int(signf(actual.r) != signf(expected.r))
			var actual_ink = patterned.get_pixel(x,y).srgb_to_linear()-unlit.get_pixel(x,y).srgb_to_linear()
			var expected_ink = original_pattern.get_pixel(x,y).srgb_to_linear()-original_base.get_pixel(x,y).srgb_to_linear()
			var error = actual_ink-expected_ink
			contrast_error = maxf(contrast_error,maxf(absf(error.r),maxf(absf(error.g),absf(error.b))))
	check(pattern_errors == 0 and contrast_error < 2.01/255.0,
		"habitat mud matches the original rendered pixel pattern and full contrast within output quantization")
	renderer.island_ground_enabled = true
	renderer.foliage_lighting = true
	renderer.mud_detail_enabled = false
	var quiet = await capture()
	renderer.mud_detail_enabled = true
	var lit_pattern = await capture()
	check(_differences(quiet,lit_pattern,Rect2i(24,24,496,496)) > 300,
		"the original mud relief remains visible under live sunlight")
	renderer.sun_slope = Vector2(.8,.3)
	check(_differences(quiet,await capture(),Rect2i(24,24,496,496)) > 100,"clean habitat retains live sun and its own broad relief")
	check(world.snapshot() == saved,"cleaning ground pigments never edits terrain or objects")
	print("HABITAT_ORIGINAL_PATTERN: ",highlights," bright pixels; shaded=",darkened,"; maximum_display_delta=",strongest*255.0,
		"; pattern_errors=",pattern_errors,"; linear_contrast_error=",contrast_error)
	renderer.island_ground_enabled = false
	renderer.foliage_lighting = false
	renderer.sun_slope = Vector2(-.7,-.8)

func _check_chunk_seams() -> void:
	# One mesh covers all four chunks. Give each mud stencil its actual native
	# atlas address and world phase, including the halves cut by chunk edges.
	var world = WorldData.new(64, 12345)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, 0, WorldTypes.Tile.MUD)
	world.notifications_enabled = true
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	var reference = SubViewport.new()
	reference.size = viewport.size
	reference.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(reference)
	var surface = FoliageViewport.new()
	reference.add_child(surface)
	surface.configure(renderer._visuals)
	surface.set_grass_enabled(false)
	for key in ["environmental_animation", "foliage_lighting", "cloud_shadows", "water_effects"]:
		surface.set_parameter(key, false)
	surface.set_parameter("mud_seed", float(world.world_seed & 65535))
	surface.set_parameter("meadow_enabled", false)
	surface.set_parameter("island_ground_enabled", false)
	surface.set_parameter("mud_detail_enabled", true)
	var builder = ChunkMeshBuffer.new()
	builder.configure(renderer._visuals.texture_size)
	for y in range(-1,64):
		for x in range(-1,64):
			var cell = Vector2i(x,y)
			var region = renderer._visuals.terrain_region(15,cell,15)
			var rect = Rect2(Vector2(cell)*WorldTypes.CELL_SIZE+Vector2.ONE*(WorldTypes.CELL_SIZE/2),Vector2.ONE*WorldTypes.CELL_SIZE)
			var phase = rect.position.posmod(65536.0)
			builder.quad(rect,region,Vector4(phase.x,phase.y,0,3),region)
	var quad = MeshInstance3D.new()
	quad.mesh = surface._make_surface(FoliageChunkBuilder.ground_arrays(builder.finish(), RenderKernel.new()))
	quad.material_override = surface.terrain_material
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	surface.scene.add_child(quad)
	for zoom in [1.0, 1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272.3, 272.7) - Vector2(256, 256) * zoom
		surface.scale = renderer.scale
		surface.position = renderer.position
		surface.sync_camera()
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
	reference.queue_free()

func _differences(first: Image, second: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count
