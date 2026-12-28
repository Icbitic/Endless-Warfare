extends SceneTree

# Development capture of actual generated scenery with the production renderer.
# A static review with --still, or a sixteen-second environment excerpt.
const FPS = 24
const DURATION = 16
var renderers: Array[WorldRenderer] = []
var foliage_review = false
var layout_scale = 1.0
var animate = true

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Environment previews require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	foliage_review = args.has("--foliage")
	animate = not args.has("--still")
	# Display-size comparison only: the production renderer still rasterizes
	# eight native pixels per simulation cell at either capture size.
	layout_scale = 1674.0 / 1040.0 if args.has("--reference-layout") else 1.0
	var directory = args[0] if not args.is_empty() else "user://environment-preview"
	# Optional fixed clock and zoom allow art reviews at different cloud phases.
	var start_seconds = maxf(0.0, args[1].to_float()) if args.size() > 1 else 0.0
	var zoom = clampf(args[2].to_float(), 1.0, 6.0) if args.size() > 2 else 0.0
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		quit(1)
		return
	var fixture = IslandFixture.woodland_ruin()
	var world: WorldData = fixture.world
	var canvas = SubViewport.new()
	canvas.size = Vector2i((Vector2(1040, 584) * layout_scale).round())
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19212a")
	canvas.add_child(background)
	if foliage_review:
		_panel(canvas, Vector2(8, 32) * layout_scale, world, _meadow_focus(world), (zoom if zoom > 0.0 else 4.0) * layout_scale, "Grass clumps and open clearings")
		_panel(canvas, Vector2(528, 32) * layout_scale, world, _woodland_focus(world), (zoom if zoom > 0.0 else 4.0) * layout_scale, "Woodland / anchored crowns")
	else:
		_panel(canvas, Vector2(8, 32) * layout_scale, world, _woodland_focus(world), (zoom if zoom > 0.0 else 4.0) * layout_scale, "Cloud shadows over woodland")
		_panel(canvas, Vector2(528, 32) * layout_scale, world, Vector2(fixture.report.ruins[0].bounds.get_center()) + Vector2(0.5, 0.5), (zoom if zoom > 0.0 else 3.0) * layout_scale, "Cloud shadows over abandoned ruins")
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline and not _idle():
		await process_frame
	if not _idle():
		push_error("Preview chunks did not settle")
		quit(1)
		return
	var frames = 1 if args.has("--still") else FPS * DURATION
	for frame in range(frames):
		for renderer in renderers:
			renderer.set_animation_time(start_seconds + float(frame) / FPS)
		# A still must settle both the 3D pass and its containing viewports.
		for pass_index in range(3 if not animate else 1):
			await process_frame
			RenderingServer.force_draw(false)
		var image = canvas.get_texture().get_image()
		if image.save_png(directory.path_join("frame-%04d.png" % frame)) != OK:
			quit(1)
			return
		if not animate:
			for renderer in renderers:
				renderer.set_animation_time(start_seconds + 37.125)
			for pass_index in range(3):
				await process_frame
				RenderingServer.force_draw(false)
			if image.get_data() != canvas.get_texture().get_image().get_data():
				push_error("Disabled environmental animation must produce identical stills at different clocks")
				quit(1)
				return
			print("ENVIRONMENT_FREEZE_RESULT: PASS; identical pixels across 37.125 seconds")
	print("ENVIRONMENT_PREVIEW_RESULT: PASS; seed=99; start=", start_seconds, "; zoom=", zoom, "; ", frames, " frames; ", directory)
	quit()

func _panel(canvas: SubViewport, position: Vector2, world: WorldData, focus: Vector2, zoom: float, title: String) -> void:
	var view = SubViewport.new()
	view.size = Vector2i((Vector2(504, 544) * layout_scale).round())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = animate
	renderer.cloud_shadows = not foliage_review
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	renderers.append(renderer)
	var display = TextureRect.new()
	display.position = position.round()
	display.size = Vector2(view.size)
	display.texture = view.get_texture()
	canvas.add_child(display)
	var label = Label.new()
	label.position = (position - Vector2(0, 28) * layout_scale).round()
	label.text = title
	label.add_theme_font_size_override("font_size", roundi(18 * layout_scale))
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

func _meadow_focus(world: WorldData) -> Vector2:
	var best = Vector2(128, 128)
	var score = -INF
	for y in range(12, world.map_size - 12, 4):
		for x in range(12, world.map_size - 12, 4):
			var candidate = 0
			for row in range(y - 8, y + 8):
				for column in range(x - 8, x + 8):
					candidate += 1 if world.get_cell(column, row, 0) == WorldTypes.Tile.LAND else -4
					candidate -= 4 * int(world.get_cell(column, row, 5) >= 0)
					candidate -= 8 * int(world.get_cell(column, row, 2) >= 0 or world.get_cell(column, row, 4) >= 0)
			if candidate > score:
				score = candidate
				best = Vector2(x, y)
	return best
