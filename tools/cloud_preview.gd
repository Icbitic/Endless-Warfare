extends SceneTree

# Review actual generated scenery with default production cloud settings.
# --still saves one gallery; --time=seconds skips the search for a visible front.
const FPS = 24
const DURATION = 16
var renderers: Array[WorldRenderer] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Cloud previews require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://cloud-preview"
	var start = -1.0
	for arg in args:
		if arg.begins_with("--time="):
			start = arg.trim_prefix("--time=").to_float()
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_error("Cannot create cloud preview directory")
		quit(1)
		return
	var world: WorldData = IslandFixture.create(99).world
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1280, 768)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19282e")
	canvas.add_child(background)
	_panel(canvas, Rect2i(12, 44, 832, 712), world, Vector2.ONE * world.map_size * 0.5, 0.5, "Cloud shadows · landscape scale")
	_panel(canvas, Rect2i(860, 44, 408, 712), world, Vector2(172, 168), 3.0, "Pixel detail")
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	await _settle()
	if start < 0.0:
		# Choose a real phase with both sunlight and shade. Coverage, speed, size
		# and height stay at their gameplay defaults throughout the art review.
		var overview = renderers[0]
		overview._set_environment_parameter("environment_debug", 1)
		overview.cloud_shadows = false
		await _draw(0.0)
		var clear = overview.get_viewport().get_texture().get_image()
		overview.cloud_shadows = true
		var best_score = -1.0
		for seconds in range(0, 2049, 32):
			await _draw(seconds)
			var image = overview.get_viewport().get_texture().get_image()
			var shaded = 0
			var ground = 0
			for y in range(8, image.get_height() - 8, 8):
				for x in range(8, image.get_width() - 8, 8):
					if clear.get_pixel(x, y).a > 0.99 and clear.get_pixel(x, y).r < 0.01:
						ground += 1
						shaded += int(image.get_pixel(x, y).r > 0.99)
			var fraction = float(shaded) / maxi(1, ground)
			var score = minf(fraction, 1.0 - fraction)
			if score > best_score:
				best_score = score
				start = seconds
			if score > 0.25:
				break
		if best_score < 0.025:
			push_error("No visible production cloud front found for art review")
			quit(1)
			return
		overview._set_environment_parameter("environment_debug", 0)
	# Frame the detail camera at an actual cloud edge over vegetation, so the
	# gallery can judge height-aware leaf reception as well as the broad shape.
	var overview = renderers[0]
	overview._set_environment_parameter("environment_debug", 1)
	overview.cloud_shadows = false
	await _draw(start)
	var clear = overview.get_viewport().get_texture().get_image()
	overview.cloud_shadows = true
	await _draw(start)
	var shadow = overview.get_viewport().get_texture().get_image()
	var focus = _detail_focus(world, overview, clear, shadow)
	var detail = renderers[1]
	detail.position = Vector2(detail.get_viewport_rect().size) * 0.5 - focus * WorldTypes.CELL_SIZE * detail.scale
	overview._set_environment_parameter("environment_debug", 0)
	await _settle()
	for frame in range(1 if "--still" in args else FPS * DURATION):
		await _draw(start + float(frame) / FPS)
		var image = canvas.get_texture().get_image()
		if frame == 0:
			if image.save_png(directory.path_join("cloud-gallery.png")) != OK:
				quit(1)
				return
		if "--still" not in args:
			if image.save_png(directory.path_join("frame-%04d.png" % frame)) != OK:
				quit(1)
				return
	print("CLOUD_PREVIEW_RESULT: PASS; seed=99; start=", start, "; detail=", focus, "; ", directory)
	quit()

func _panel(canvas: SubViewport, rect: Rect2i, world: WorldData, focus: Vector2, zoom: float, title: String) -> void:
	var view = SubViewport.new()
	view.size = rect.size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(rect.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	renderers.append(renderer)
	var display = TextureRect.new()
	display.position = rect.position
	display.texture = view.get_texture()
	canvas.add_child(display)
	var label = Label.new()
	label.position = Vector2(rect.position) - Vector2(0, 34)
	label.text = title
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", Color("e3e9d4"))
	canvas.add_child(label)

func _settle() -> void:
	# View demand is published by node processing after process_frame signals.
	await process_frame
	await process_frame
	var deadline = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderers.all(func(renderer: WorldRenderer): return renderer.is_idle()):
			return
	push_error("Cloud preview did not finish streaming")
	quit(1)

func _detail_focus(world: WorldData, overview: WorldRenderer, clear: Image, shadow: Image) -> Vector2:
	var best = Vector2(172, 168)
	var best_score = -1
	for y in range(16, shadow.get_height() - 16, 8):
		for x in range(16, shadow.get_width() - 16, 8):
			if clear.get_pixel(x, y).a < 0.99 or clear.get_pixel(x, y).r > 0.01:
				continue
			var current = shadow.get_pixel(x, y).r > 0.99
			var edge = false
			for offset in [Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 12), Vector2i(0, -12)]:
				var p = Vector2i(x, y) + offset
				# Exclude object-shadow boundaries inside a cloud's shaded area.
				if clear.get_pixelv(p).a > 0.99 and clear.get_pixelv(p).r < 0.01:
					edge = edge or current != (shadow.get_pixelv(p).r > 0.99)
			if not edge:
				continue
			var cell = Vector2i((overview.to_local(Vector2(x, y)) / WorldTypes.CELL_SIZE).floor())
			if world.get_cell(cell.x, cell.y, WorldTypes.Layer.TERRAIN) != WorldTypes.Tile.LAND:
				continue
			var score = 0
			for dy in range(-4, 5):
				for dx in range(-4, 5):
					score += int(world.get_cell(cell.x + dx, cell.y + dy, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.LAND)
					score += int(world.get_cell(cell.x + dx, cell.y + dy, WorldTypes.Layer.PLANT) in [WorldTypes.Tile.TREE, WorldTypes.Tile.BUSH]) * 4
			if score > best_score:
				best_score = score
				best = Vector2(cell) + Vector2(0.5, 0.5)
	return best

func _draw(seconds: float) -> void:
	for renderer in renderers:
		renderer.set_animation_time(seconds)
	# Reflections, the world and gallery are dependent viewport draws.
	for pass_index in range(2):
		await process_frame
		RenderingServer.force_draw(false)
