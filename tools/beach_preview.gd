extends SceneTree

# Production world/lighting captures, with a fixed clock for reproducibility.
const SEEDS = [12345, 42, 1, 99]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Beach previews require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://beach-previews"
	DirAccess.make_dir_recursive_absolute(directory)
	var viewport = SubViewport.new()
	viewport.size = Vector2i(960, 640)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	renderer.set_animation_time(3.0)
	var gallery = Image.create(1936, 1296, false, Image.FORMAT_RGB8)
	gallery.fill(Color("#19212a"))
	for index in range(SEEDS.size()):
		var world = WorldData.new(256, SEEDS[index])
		var generator = TerrainGenerator.new()
		if generator.generate(world) != OK:
			quit(1)
			return
		renderer.scale = Vector2.ONE * 3.0
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(_focus(world)) * 8.0 * 3.0
		renderer.bind_world(world)
		var deadline = Time.get_ticks_msec() + 10000
		while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
			await process_frame
		if not renderer.is_idle():
			push_error("Beach preview did not finish streaming")
			quit(1)
			return
		await process_frame
		RenderingServer.force_draw(false)
		var image = viewport.get_texture().get_image()
		if image.save_png(directory.path_join("beach-%d.png" % SEEDS[index])) != OK:
			quit(1)
			return
		image.convert(Image.FORMAT_RGB8)
		gallery.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(index % 2, index / 2) * Vector2i(976, 656))
		print("BEACH_PREVIEW: seed=", SEEDS[index], " ", generator.report.beaches)
	if gallery.save_png(directory.path_join("beach-gallery.png")) != OK:
		quit(1)
		return
	print("BEACH_PREVIEW_RESULT: PASS; ", ProjectSettings.globalize_path(directory))
	quit()

func _focus(world: WorldData) -> Vector2i:
	var best = Vector2i.ZERO
	var score = 0
	for by in range(1, world.map_size / 8 - 2):
		for bx in range(1, world.map_size / 8 - 2):
			var sand = 0
			var wet = 0
			var water = 0
			for y in range(by * 8, by * 8 + 16):
				for x in range(bx * 8, bx * 8 + 16):
					var tile = world.get_cell(x, y, 0)
					sand += int(tile == WorldTypes.Tile.SAND)
					wet += int(tile == WorldTypes.Tile.WET_SAND)
					water += int(tile == WorldTypes.Tile.WATER)
			if wet > 4 and water > 8 and sand > score:
				score = sand
				best = Vector2i(bx * 8 + 8, by * 8 + 8)
	return best
