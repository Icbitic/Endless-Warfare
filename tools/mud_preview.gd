extends "res://tools/vegetation_preview.gd"

# Compare a render-only treatment on identical production terrain at one clock.
func _run():
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Mud previews require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/mud"
	DirAccess.make_dir_recursive_absolute(directory)
	var arch = OceanAtlas.archipelago(Vector2i.ZERO, 12345)
	var generated = OceanTerrain.generate_island(arch.islands[0], 12345, TerrainGenerationProfile.new(), ContentRegistry.built_in(), arch)
	if generated.error != OK:
		quit(1)
		return
	var world: WorldData = generated.world
	var focus = _focus(world, true)
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1480, 1000)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19252a")
	canvas.add_child(background)
	_label(canvas, Vector2(20, 12), "Muddy ground / pixel surface detail", 26)
	_label(canvas, Vector2(20, 46), "Same island, vegetation and lighting. Broken sediment strokes, scattered clods and sun-responsive relief.", 17)
	for row in range(2):
		for column in range(2):
			var detailed = column == 1
			var position = Vector2(20 + column * 740, 110 + row * 460)
			_panel(canvas, position, world, focus, ("After / textured mud" if detailed else "Before / original flat tile") + (" / close-up" if row else ""))
			var renderer = renderers.back()
			renderer.mud_detail_enabled = detailed
			if row:
				renderer.scale = Vector2.ONE * 6.0
				renderer.position = Vector2(350, 200) - (Vector2(focus) + Vector2.ONE * 0.5) * WorldTypes.CELL_SIZE * 6.0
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
		push_error("Mud preview failed to settle")
		quit(1)
		return
	for _frame in range(4):
		await process_frame
	RenderingServer.force_draw(false)
	if canvas.get_texture().get_image().save_png(directory.path_join("mud-comparison.png")) != OK:
		quit(1)
		return
	print("MUD_PREVIEW: PASS; ", ProjectSettings.globalize_path(directory))
	quit()
