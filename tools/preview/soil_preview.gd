extends SceneTree

# Production artwork and renderer; no save or settings file is modified.
var renderers: Array[WorldRenderer] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Soil previews require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/soil"
	var seed_value = int(args[1]) if args.size() > 1 else 12345
	DirAccess.make_dir_recursive_absolute(directory)
	var profile = TerrainGenerationProfile.new()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
	var source = OceanTerrain.generate_island(arch.islands[0], seed_value, profile, ContentCatalog.built_in(), arch)
	if source.error != OK:
		quit(1)
		return
	var world: WorldData = source.world
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, profile)
	for y in range(context.size):
		for x in range(context.size):
			context.land[y * context.size + x] = int(world.get_cell(x, y, 0) != WorldTypes.Tile.WATER)
	context.find_islands()
	var habitat = context.habitat()
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1600, 1000)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19252a")
	canvas.add_child(background)
	_label(canvas, Vector2(20, 16), "Grass islands, sheltered wet ground", 30)
	_label(canvas, Vector2(20, 60), "Seed %d / %.1f%% mud by land area / Fixed sunlight and original artwork" % [seed_value,
		100.0 * (source.report.soil.painted_mud_cells - source.report.beaches.replaced_mud_cells) / source.report.land_cells], 20)
	var bounds: Rect2i = source.report.islands[0].bounds.grow(12)
	var zoom = minf(920.0 / (bounds.size.x * WorldTypes.CELL_SIZE), 820.0 / (bounds.size.y * WorldTypes.CELL_SIZE))
	_panel(canvas, Vector2(20, 140), Vector2i(920, 820), world, bounds.get_center(), zoom, "Complete home island")
	_panel(canvas, Vector2(970, 140), Vector2i(610, 390), world, _focus(world, context, habitat, false), 3.0, "Exposed coast / grass and beaches")
	var wet_title = "Sheltered pool / localized muddy banks" if habitat.pool_distance.has(0) else "Damp pocket / localized mud"
	_panel(canvas, Vector2(970, 570), Vector2i(610, 390), world, _focus(world, context, habitat, true), 3.0, wet_title)
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 30000
	while not _idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _idle():
		push_error("Soil preview failed to settle")
		quit(1)
		return
	for frame in range(4):
		await process_frame
	RenderingServer.force_draw(false)
	var error = canvas.get_texture().get_image().save_png(directory.path_join("soil.png"))
	print("SOIL_PREVIEW: ", "PASS" if error == OK else "FAIL", "; ", ProjectSettings.globalize_path(directory))
	quit(0 if error == OK else 1)

func _label(canvas: SubViewport, position: Vector2, text: String, size: int) -> void:
	var label = Label.new()
	label.position = position
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	canvas.add_child(label)

func _panel(canvas: SubViewport, position: Vector2, size: Vector2i, world: WorldData, focus: Vector2i, zoom: float, title: String) -> void:
	var view = SubViewport.new()
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.max_cached_chunks = 256
	renderer.max_active_chunks = 256
	renderer.cloud_shadows = false
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(size) * 0.5 - (Vector2(focus) + Vector2.ONE * 0.5) * WorldTypes.CELL_SIZE * zoom
	view.add_child(renderer)
	renderer.set_animation_time(3.0)
	renderer.bind_world(world)
	renderers.append(renderer)
	var display = TextureRect.new()
	display.position = position
	display.size = Vector2(size)
	display.texture = view.get_texture()
	canvas.add_child(display)
	_label(canvas, position - Vector2(0, 30), title, 20)

func _focus(world: WorldData, context: TerrainGenerationContext, habitat: TerrainHabitat, pool: bool) -> Vector2i:
	var best = context.center
	var best_score = -INF
	var has_pool = habitat.pool_distance.has(0)
	var candidates = context.shores.duplicate()
	if pool and not has_pool:
		candidates.clear()
		for cell in range(context.land.size()):
			if context.land[cell] != 0 and world.get_cell(cell % context.size, cell / context.size, 0) == WorldTypes.Tile.MUD:
				candidates.append(cell)
	for cell in candidates:
		if has_pool and (habitat.pool_distance[cell] == 0) != pool:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		var score = 0.0
		for y in range(maxi(0, pos.y - 8), mini(context.size, pos.y + 9)):
			for x in range(maxi(0, pos.x - 8), mini(context.size, pos.x + 9)):
				var ground = world.get_cell(x, y, 0)
				var preferred = ground == WorldTypes.Tile.MUD if pool else ground == WorldTypes.Tile.SAND
				score += 3.0 if preferred else 0.0
				score += 0.1 if ground == WorldTypes.Tile.LAND else 0.0
		if score > best_score:
			best_score = score
			best = pos
	return best

func _idle() -> bool:
	return renderers.all(func(renderer: WorldRenderer): return renderer.is_idle())
