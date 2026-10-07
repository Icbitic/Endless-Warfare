extends SceneTree

# Development capture of actual generated scenery with the production renderer.
# A sixteen-second excerpt of continuous cloud drift and looping foliage.
const FPS = 24
const DURATION = 16
var renderers: Array[WorldRenderer] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Environment previews require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://environment-preview"
	# Optional fixed clock and zoom allow art reviews at different cloud phases.
	var start_seconds = maxf(0.0, args[1].to_float()) if args.size() > 1 else 0.0
	var zoom = clampf(args[2].to_float(), 1.0, 6.0) if args.size() > 2 else 0.0
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		quit(1)
		return
	var world = WorldData.new(256, 99)
	var generator = TerrainGenerator.new()
	if generator.generate(world) != OK or generator.report.farms.sites.is_empty():
		push_error("Preview seed needs a generated field")
		quit(1)
		return
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1040, 584)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19212a")
	canvas.add_child(background)
	var farm: Dictionary = generator.report.farms.sites[0]
	_panel(canvas, Vector2(8, 32), world, _woodland_focus(world), zoom if zoom > 0.0 else 4.0, "Cloud shadows over woodland")
	_panel(canvas, Vector2(528, 32), world, Vector2(farm.bounds.get_center()) + Vector2(0.5, 0.5), zoom if zoom > 0.0 else 3.0, "Cloud shadows over the fields")
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < deadline and not _idle():
		await process_frame
	if not _idle():
		push_error("Preview chunks did not settle")
		quit(1)
		return
	for frame in range(FPS * DURATION):
		for renderer in renderers:
			renderer.set_animation_time(start_seconds + float(frame) / FPS)
		await process_frame
		RenderingServer.force_draw(false)
		if canvas.get_texture().get_image().save_png(directory.path_join("frame-%04d.png" % frame)) != OK:
			quit(1)
			return
	print("ENVIRONMENT_PREVIEW_RESULT: PASS; seed=99; start=", start_seconds, "; zoom=", zoom, "; ", FPS * DURATION, " frames; ", directory)
	quit()

func _panel(canvas: SubViewport, position: Vector2, world: WorldData, focus: Vector2, zoom: float, title: String) -> void:
	var view = SubViewport.new()
	view.size = Vector2i(504, 544)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	renderers.append(renderer)
	var display = TextureRect.new()
	display.position = position
	display.size = Vector2(view.size)
	display.texture = view.get_texture()
	canvas.add_child(display)
	var label = Label.new()
	label.position = position - Vector2(0, 28)
	label.text = title
	label.add_theme_font_size_override("font_size", 18)
	canvas.add_child(label)

func _idle() -> bool:
	for renderer in renderers:
		if not renderer.is_idle():
			return false
	return true

func _woodland_focus(world: WorldData) -> Vector2:
	var best = Vector2(128, 128)
	var score = -INF
	for y in range(12, world.map_size - 12, 4):
		for x in range(12, world.map_size - 12, 4):
			var land = 0
			var water = 0
			var plants = 0
			var structures = 0
			for row in range(y - 8, y + 8):
				for column in range(x - 8, x + 8):
					water += int(world.get_cell(column, row, 0) == WorldTypes.Tile.WATER)
					land += int(world.get_cell(column, row, 0) == WorldTypes.Tile.LAND)
					plants += int(world.get_cell(column, row, 5) in [WorldTypes.Tile.TREE, WorldTypes.Tile.BUSH])
					structures += int(world.get_cell(column, row, 2) >= 0 or world.get_cell(column, row, 4) >= 0)
			if water < 40 or land < 60:
				continue
			var candidate = minf(water, land) + plants * 2.0 - structures * 4.0
			if candidate > score:
				score = candidate
				best = Vector2(x, y)
	return best
