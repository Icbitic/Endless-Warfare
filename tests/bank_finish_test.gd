extends SceneTree

var wood: Dictionary[int, bool] = {}
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BANK_FINISH: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			return
	check(false, "bank fixture finishes streaming")

func capture() -> Image:
	for frame in range(2):
		await process_frame
		RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func _run() -> void:
	_check_fence_art()
	if DisplayServer.get_name() == "headless":
		push_error("Bank finish checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://bank-finish"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(560, 560)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * 4.0
	renderer.position = Vector2(280, 280) - Vector2(27.5, 26) * 32.0
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.foliage_lighting = false
	renderer.procedural_grass = false
	renderer.mud_detail_enabled = false
	renderer.water_effects = false
	renderer.water_reflections = false
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	renderer.set_presentation_parameter("meadow_enabled", false)
	var world = fixture()
	renderer.bind_world(world)
	await settle()
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	var styled = await capture()
	styled.save_png(directory.path_join("authored-fences.png"))
	var fence_pixels = 0
	for y in range(560):
		for x in range(560):
			fence_pixels += int(wood.has(styled.get_pixel(x, y).to_rgba32()))
	check(fence_pixels > 1500, "unlit fences retain the exported wood pigments")
	check(world.snapshot() == saved and renderer.meshes_built == builds, "authored fence rendering changes neither simulation state nor meshes")
	renderer.refresh()
	await settle()
	check(styled.get_data() == (await capture()).get_data(), "rebuilding fences retains authored pixels at horizontal and vertical seams")
	renderer.set_presentation_parameter("meadow_enabled", true)
	renderer.procedural_grass = true
	renderer.water_effects = true
	var ocean = await capture()
	ocean.save_png(directory.path_join("ocean-banks.png"))
	renderer.foliage_lighting = true
	(await capture()).save_png(directory.path_join("fence-shadows-preview.png"))
	renderer.foliage_lighting = false
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				chunk.water_bodies[index] = WorldTypes.WaterBody.POND
	renderer.bind_world(world)
	await settle()
	var pond = await capture()
	pond.save_png(directory.path_join("pond-banks.png"))
	var preview = Image.create(1120, 560, false, Image.FORMAT_RGBA8)
	preview.blit_rect(ocean, Rect2i(0, 0, 560, 560), Vector2i.ZERO)
	preview.blit_rect(pond, Rect2i(0, 0, 560, 560), Vector2i(560, 0))
	preview.save_png(directory.path_join("bank-and-fence-preview.png"))
	# A close view includes both the inward elbow and outward cap of the same
	# ledge, so source rounding can be inspected at the user's viewing scale.
	renderer.scale = Vector2.ONE * 8.0
	renderer.position = Vector2(280, 280) - Vector2(34.5, 20.5) * 64.0
	renderer.procedural_grass = false
	await settle()
	var pond_detail = await capture()
	pond_detail.save_png(directory.path_join("pond-rounded-banks.png"))
	for chunk: WorldChunkData in world.chunks.values():
		chunk.water_bodies.fill(WorldTypes.WaterBody.OCEAN)
	renderer.bind_world(world)
	await settle()
	var ocean_detail = await capture()
	ocean_detail.save_png(directory.path_join("ocean-rounded-banks.png"))
	preview.blit_rect(ocean_detail, Rect2i(0, 0, 560, 560), Vector2i.ZERO)
	preview.blit_rect(pond_detail, Rect2i(0, 0, 560, 560), Vector2i(560, 0))
	preview.save_png(directory.path_join("rounded-bank-closeup.png"))
	print("BANK_FINISH_RESULT: ", "PASS" if failures == 0 else "FAIL", "; fence_pixels=", fence_pixels)
	quit(0 if failures == 0 else 1)

func _check_fence_art() -> void:
	var source = Image.load_from_file("res://asset/Tiles.png")
	var imported: Image = load("res://asset/Tiles.png").get_image()
	var visuals = TileVisuals.new()
	var compiled = visuals.texture.get_image()
	var tiles: TileSetAtlasSource = load("res://tilesets/fence.tres").get_source(0)
	var masks: Dictionary = tiles.get_meta("variants")
	check(tiles.texture_region_size == Vector2i.ONE * WorldTypes.CELL_PIXELS and masks.size() == 16, "each connection has a native sixteen-pixel drawing")
	for mask in masks:
		var region = tiles.get_tile_texture_region(masks[mask][0])
		for y in range(WorldTypes.CELL_PIXELS):
			for x in range(WorldTypes.CELL_PIXELS):
				var point = region.position + Vector2i(x, y)
				var expected = source.get_pixelv(point)
				check(expected.a in [0.0, 1.0], "the fence uses a clean native silhouette")
				var pixel = imported.get_pixelv(point)
				check(pixel.a == expected.a and (expected.a == 0.0 or pixel == expected), "import preserves binary coverage and visible timber pigment")
				if pixel.a > 0.5: wood[compiled.get_pixelv(point).to_rgba32()] = true
		var ink = source.get_region(region)
		for edge in [[2,Rect2i(0,0,16,1)],[8,Rect2i(0,0,1,16)],[32,Rect2i(15,0,1,16)],[128,Rect2i(0,15,16,1)]]:
			check(ink.get_region(edge[1]).is_invisible() == ((mask & edge[0]) == 0), "rail endpoints match every declared connection")
		for y in [-33, -32, -1, 0, 1, 31, 32, 33]:
			check(visuals.tile_region(WorldTypes.Tile.FENCE, WorldTypes.Layer.FENCE, mask, Vector2i(23, y)) == Rect2(region), "fence selection is consistent across signed chunk boundaries")

func fixture() -> WorldData:
	var world = WorldData.new(64, 42)
	world.notifications_enabled = false
	for cy in range(2):
		for cx in range(2):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			for y in range(32):
				for x in range(32):
					var point = Vector2i(cx * 32 + x, cy * 32 + y)
					var land = Rect2i(4, 6, 28, 36).has_point(point) or Rect2i(32, 20, 6, 14).has_point(point)
					chunk.terrain[y * 32 + x] = WorldTypes.Tile.LAND if land else WorldTypes.Tile.WATER
					chunk.elevation[y * 32 + x] = 8.0 if land else -4.0
			world.chunks[Vector2i(cx, cy)] = chunk
	for y in range(18, 33):
		world.set_cell(23, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for x in range(19, 31):
		for y in [23, 32]:
			world.set_cell(x, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	# Four corner directions, clear endpoints and a gate on dry land. The
	# separate lower run straddles a chunk boundary.
	for x in range(27, 36):
		for y in [25, 30]:
			world.set_cell(x, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for y in range(25, 31):
		for x in [27, 35]:
			if y != 28:
				world.set_cell(x, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.notifications_enabled = true
	return world
