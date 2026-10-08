extends SceneTree

var seed_value = 12345

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 60
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/ocean/elevation"
	seed_value = int(args[1]) if args.size() > 1 else 12345
	DirAccess.make_dir_recursive_absolute(directory)
	var arch = OceanAtlas.archipelago(Vector2i.ZERO, seed_value)
	var extent = Rect2i(arch.center - Vector2i.ONE * 3500, Vector2i.ONE * 7000)
	if not args.has("--closeups"):
		_chart(extent, 1024).save_png(directory.path_join("archipelago.png"))
		_chart(Rect2i(-40000, -40000, 80000, 80000), 768).save_png(directory.path_join("ocean.png"))
	var profile = TerrainGenerationProfile.new()
	var first: Dictionary = arch.islands[0]
	var source = OceanTerrain.generate_island(first, seed_value, profile, ContentRegistry.built_in())
	var image = Image.create(source.world.map_size, source.world.map_size, false, Image.FORMAT_RGB8)
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var height: float = source.heights[y * image.get_width() + x]
			var tile = source.world.get_cell(x, y, 0)
			var color = _color(height)
			if tile in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]:
				color = Color("e8cc8c") if tile == WorldTypes.Tile.SAND else Color("bba77a")
			elif tile == WorldTypes.Tile.MUD:
				color = Color("82724e")
			elif source.world.has_cell(x, y, 5):
				color = color.darkened(0.18)
			if source.world.has_cell(x, y, 2):
				color = Color("b4afa2")
			if source.world.has_cell(x, y, 4):
				color = Color("444451")
			image.set_pixel(x, y, color)
	image.resize(1024, 1024, Image.INTERPOLATE_NEAREST)
	image.save_png(directory.path_join("home-island.png"))
	var file = FileAccess.open(directory.path_join("layout.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"seed": seed_value, "archipelago": arch.id, "islands": arch.islands.map(func(recipe): return {"id": recipe.id, "center": [recipe.center.x, recipe.center.y], "radius": recipe.radius, "habitable": recipe.habitable})}, "\t"))
	file.close()
	if DisplayServer.get_name() != "headless":
		await _closeups(directory, first, source)
	print("INFINITE_PREVIEW: ", directory)
	quit(0)

func _chart(area: Rect2i, resolution: int) -> Image:
	var arches = OceanAtlas.query(area, seed_value)
	var elevation = OceanElevation.new(seed_value, arches)
	var image = Image.create(resolution, resolution, false, Image.FORMAT_RGB8)
	for y in range(resolution):
		for x in range(resolution):
			var cell = area.position + Vector2i(x * area.size.x / resolution, y * area.size.y / resolution)
			var height = elevation.seabed(cell)
			for arch in arches:
				if not arch.bounds.has_point(cell):
					continue
				for recipe in arch.islands:
					if recipe.bounds.has_point(cell):
						height = maxf(height, elevation.height(cell, recipe))
			image.set_pixel(x, y, _color(height))
	return image

func _color(height: float) -> Color:
	if height > 0.0:
		return Color("7b9848").lerp(Color("a0ac68"), minf(height / 250.0, 0.4))
	var depth = -height
	var shelf = floorf(clampf(depth / 110.0, 0.0, 1.0) * 12.0) / 12.0
	var basin = floorf(clampf((depth - 90.0) / 480.0, 0.0, 1.0) * 12.0) / 12.0
	return Color(0.43, 0.67, 0.59).lerp(Color(0.28, 0.49, 0.49), shelf).lerp(Color(0.13, 0.25, 0.36), basin)

func _closeups(directory: String, first: Dictionary, source: Dictionary) -> void:
	var viewport = SubViewport.new()
	viewport.size = Vector2i(1024, 768)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	viewport.add_child(renderer)
	var world = WorldData.new(0, seed_value)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": TerrainGenerationProfile.new().snapshot(),
		"start": [first.center.x, first.center.y], "streaming": ProceduralTerrain.descriptor(null, true)}
	var stream = TerrainStream.new()
	stream.prefetch_regions = 0
	root.add_child(stream)
	stream.bind_world(world)
	renderer.bind_world(world)
	var coast = source.report.islands[0].bounds.position
	var target = Vector2i(source.world.map_size / 2 + first.radius / 2, source.world.map_size / 2)
	var distance = INF
	for y in range(source.world.map_size):
		for x in range(source.world.map_size):
			if source.world.get_cell(x, y, 0) == WorldTypes.Tile.SAND and Vector2i(x, y).distance_squared_to(target) < distance:
				coast = Vector2i(x, y)
				distance = coast.distance_squared_to(target)
	var focuses = [{"name": "landscape", "cell": first.center}, {"name": "coast", "cell": first.bounds.position + coast}]
	for focus in focuses:
		renderer.set_origin(WorldData.chunk_at(focus.cell) * 32)
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(focus.cell - renderer.cell_origin) * WorldTypes.CELL_SIZE
		stream.request_view(renderer.visible_cell_rect())
		renderer._process(0.0)
		await process_frame
		var deadline = Time.get_ticks_msec() + 90000
		while (not renderer.is_idle() or not stream.is_idle()) and Time.get_ticks_msec() < deadline:
			await process_frame
		if not renderer.is_idle():
			push_error("Ocean preview failed to settle")
			return
		print("INFINITE_CLOSEUP ", focus.name, ": ", {"origin": renderer.cell_origin, "visible": renderer.visible_cell_rect(), "regions": world.regions.keys(), "active": renderer.active_chunks.size(), "desired": renderer._desired.size(), "foliage_rect": renderer._foliage_pass._last_rect})
		# Wait for the resized 3D viewport as well as the parent composite.
		await process_frame
		await RenderingServer.frame_post_draw
		RenderingServer.force_draw(false)
		viewport.get_texture().get_image().save_png(directory.path_join(focus.name + ".png"))
