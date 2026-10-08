extends SceneTree

# Fixed-clock captures of the production renderer, with identical geography
# and artwork on both sides. No user save or settings file is changed.
var renderers: Array[WorldRenderer] = []

func _initialize():
	call_deferred("_run")

func _run():
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Vegetation previews require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/vegetation"
	DirAccess.make_dir_recursive_absolute(directory)
	var profile = TerrainGenerationProfile.new()
	var arch = OceanAtlas.archipelago(Vector2i.ZERO, 12345)
	var old_profile = profile.copy()
	old_profile.vegetation_ecology = 0
	var old = OceanTerrain.generate_island(arch.islands[0], 12345, old_profile, ContentRegistry.built_in(), arch)
	var current = OceanTerrain.generate_island(arch.islands[0], 12345, profile, ContentRegistry.built_in(), arch)
	if old.error != OK or current.error != OK:
		quit(1)
		return
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1480, 1000)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19252a")
	canvas.add_child(background)
	_label(canvas, Vector2(20, 12), "Vegetation shaped by the ground", 26)
	_label(canvas, Vector2(20, 46), "Seed 12345 / Same island, artwork and lighting. Coastal mud stays open; firmer ground supports woodland.", 17)
	var coast = _focus(old.world, true)
	var inland = _focus(old.world, false)
	_panel(canvas, Vector2(20, 110), old.world, coast, "Before / exposed muddy coast")
	_panel(canvas, Vector2(760, 110), current.world, coast, "After / sparse growth on wet mud")
	_panel(canvas, Vector2(20, 570), old.world, inland, "Before / inland woodland")
	_panel(canvas, Vector2(760, 570), current.world, inland, "After / woodland on firmer ground")
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 15000
	while not _idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _idle():
		push_error("Vegetation preview failed to settle")
		quit(1)
		return
	for _frame in range(4):
		await process_frame
	RenderingServer.force_draw(false)
	if canvas.get_texture().get_image().save_png(directory.path_join("vegetation-comparison.png")) != OK:
		quit(1)
		return
	print("VEGETATION_PREVIEW: PASS; ", ProjectSettings.globalize_path(directory))
	quit()

func _label(canvas: SubViewport, position: Vector2, text: String, font_size: int):
	var label = Label.new()
	label.position = position
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	canvas.add_child(label)

func _panel(canvas: SubViewport, position: Vector2, world: WorldData, focus: Vector2i, title: String):
	var view = SubViewport.new()
	view.size = Vector2i(700, 400)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.scale = Vector2.ONE * 3.0
	renderer.position = Vector2(view.size) * 0.5 - (Vector2(focus) + Vector2.ONE * 0.5) * WorldTypes.CELL_SIZE * 3.0
	view.add_child(renderer)
	renderer.set_animation_time(3.0)
	renderer.bind_world(world)
	renderers.append(renderer)
	var display = TextureRect.new()
	display.position = position
	display.size = Vector2(view.size)
	display.texture = view.get_texture()
	canvas.add_child(display)
	_label(canvas, position - Vector2(0, 30), title, 20)

func _idle() -> bool:
	for renderer in renderers:
		if not renderer.is_idle():
			return false
	return true

func _focus(world: WorldData, coastal: bool) -> Vector2i:
	var best = Vector2i(world.map_size / 2, world.map_size / 2)
	var best_score = -INF
	for y in range(16, world.map_size - 16, 4):
		for x in range(16, world.map_size - 16, 4):
			var mud = 0
			var grass = 0
			var water = 0
			var plants = 0
			var wet_trees = 0
			var structures = 0
			for row in range(y - 6, y + 6):
				for column in range(x - 8, x + 8):
					var ground = world.get_cell(column, row, 0)
					var plant = world.get_cell(column, row, WorldTypes.Layer.PLANT)
					mud += int(ground == WorldTypes.Tile.MUD)
					grass += int(ground == WorldTypes.Tile.LAND)
					water += int(ground == WorldTypes.Tile.WATER)
					plants += int(plant in [WorldTypes.Tile.TREE, WorldTypes.Tile.BUSH])
					wet_trees += int(ground == WorldTypes.Tile.MUD and plant in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE])
					structures += int(world.get_cell(column, row, WorldTypes.Layer.FLOOR) >= 0 or world.get_cell(column, row, WorldTypes.Layer.WALL) >= 0)
			if coastal and (water < 10 or mud < 25):
				continue
			if not coastal and (water > 5 or grass < 120):
				continue
			var score = wet_trees * 5.0 + mud * 0.1 + minf(35.0, water) * 0.2 if coastal else plants + grass * 0.05
			score -= structures * 2.0
			if score > best_score:
				best_score = score
				best = Vector2i(x, y)
	return best
