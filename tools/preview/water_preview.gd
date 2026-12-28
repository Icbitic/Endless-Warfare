extends SceneTree

# Art review of production-generated terrain and the production renderer.
# --still skips the frame sequence; --time=seconds chooses its first frame.
# --coverage displays the production shoreline masks instead of surface color.
const FPS = 24
const DURATION = 24
var renderers: Array[WorldRenderer] = []
var seed_value = 99

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Water previews require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://water-preview"
	var still_only = "--still" in args
	var start_time = 0.0
	var duration = float(DURATION)
	for arg in args:
		if arg.begins_with("--time="):
			start_time = arg.trim_prefix("--time=").to_float()
		elif arg.begins_with("--seed="):
			seed_value = arg.trim_prefix("--seed=").to_int()
		elif arg.begins_with("--duration="):
			duration = clampf(arg.trim_prefix("--duration=").to_float(), 0.25, 240.0)
	DirAccess.make_dir_recursive_absolute(directory)
	var fixture = IslandFixture.create(seed_value)
	var focuses = _focuses(fixture.world)
	if focuses.pond == Vector2i(-1, -1):
		push_error("Water preview seed must contain an enclosed pond")
		quit(1)
		return
	# Island decoration fixtures deliberately omit elevation. Review the actual
	# streamed world so ocean colour and surf use production bathymetry, rather
	# than a shore-distance depth estimate or the fixture's local coordinates.
	for key in focuses:
		focuses[key] += fixture.recipe.bounds.position
	for arg in args:
		if arg.begins_with("--coast="):
			var xy = arg.trim_prefix("--coast=").split(",")
			if xy.size() == 2:
				focuses.coast = Vector2i(xy[0].to_int(), xy[1].to_int())
	var world = _streamed_world(focuses)
	if world == null:
		quit(1)
		return
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1280, 720)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19282e")
	canvas.add_child(background)
	var overview = "--overview" in args
	_panel(canvas, Vector2(12, 52), world, focuses.coast, 0.65 if overview else 3.0, "Ocean · Jess water & rounded depth tiles")
	_panel(canvas, Vector2(652, 52), world, focuses.pond, 1.25 if overview else 4.0, "Pond · sheltered water & reflections")
	if "--no-clouds" in args:
		for renderer in renderers:
			renderer.cloud_shadows = false
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline and not _idle():
		await process_frame
	if not _idle():
		push_error("Water preview did not finish streaming")
		quit(1)
		return
	if "--coverage" in args:
		for renderer in renderers:
			renderer.set_presentation_parameter("water_coverage_debug", true)
	if "--bed" in args:
		for renderer in renderers:
			renderer.set_presentation_parameter("water_bed_debug", true)
	for frame in range(1 if still_only else ceili(FPS * duration)):
		var time = start_time + float(frame) / FPS
		for renderer in renderers:
			renderer.set_animation_time(time)
		# Reflections, terrain and the gallery are dependent viewport draws.
		for pass_index in range(2):
			await process_frame
			RenderingServer.force_draw(false)
		var image = canvas.get_texture().get_image()
		if frame == 0:
			image.save_png(directory.path_join("water-gallery.png"))
			for index in range(renderers.size()):
				renderers[index].get_viewport().get_texture().get_image().save_png(directory.path_join("ocean.png" if index == 0 else "pond.png"))
		if not still_only and image.save_png(directory.path_join("frame-%04d.png" % frame)) != OK:
			quit(1)
			return
	print("WATER_PREVIEW_RESULT: PASS; seed=", seed_value, "; coast=", focuses.coast, "; pond=", focuses.pond, "; ", ProjectSettings.globalize_path(directory))
	quit()

func _streamed_world(focuses: Dictionary) -> WorldData:
	var world = WorldData.new(0, seed_value)
	world.generation_info = {"streaming": ProceduralTerrain.descriptor()}
	for focus: Vector2i in focuses.values():
		var first = ProceduralTerrain.region_at(focus - Vector2i.ONE * 160)
		var last = ProceduralTerrain.region_at(focus + Vector2i.ONE * 160)
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var coords = Vector2i(x, y)
				if world.is_area_loaded(ProceduralTerrain.region_rect(coords)):
					continue
				var generated = OceanTerrain.generate_region(coords, seed_value, TerrainGenerationProfile.new(), world.content)
				if generated.error != OK:
					push_error("Water preview region generation failed")
					return null
				RegionFixture.install(world, generated)
	return world

func _panel(canvas: SubViewport, position: Vector2, world: WorldData, focus: Vector2i, zoom: float, title: String) -> void:
	var view = SubViewport.new()
	view.size = Vector2i(616, 656)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - (Vector2(focus) + Vector2(0.5, 0.5)) * WorldTypes.CELL_SIZE * zoom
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
	label.position = position - Vector2(0, 34)
	label.text = title
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", Color("e3e9d4"))
	canvas.add_child(label)

func _idle() -> bool:
	for renderer in renderers:
		if not renderer.is_idle():
			return false
	return true

func _focuses(world: WorldData) -> Dictionary:
	var best = {"coast": Vector2i(-1, -1), "pond": Vector2i(-1, -1)}
	var scores = {"coast": -1.0, "pond": -1.0}
	for y in range(12, world.map_size - 12, 4):
		for x in range(12, world.map_size - 12, 4):
			var land = 0
			var water = 0
			var pond = 0
			var sand = 0
			var plants = 0
			for dy in range(-10, 11, 2):
				for dx in range(-10, 11, 2):
					var point = Vector2i(x + dx, y + dy)
					var coords = WorldData.chunk_at(point)
					if not world.chunks.has(coords):
						continue
					var chunk: WorldChunkData = world.chunks[coords]
					var local = point - coords * WorldTypes.CHUNK_SIZE
					var index = local.y * WorldTypes.CHUNK_SIZE + local.x
					var tile = chunk.terrain[index]
					land += int(tile != WorldTypes.Tile.WATER)
					water += int(tile == WorldTypes.Tile.WATER)
					pond += int(tile == WorldTypes.Tile.WATER and chunk.water_bodies[index] == WorldTypes.WaterBody.POND)
					sand += int(tile == WorldTypes.Tile.SAND)
					plants += int(chunk.get_cell(local, WorldTypes.Layer.PLANT) in [WorldTypes.Tile.TREE, WorldTypes.Tile.BUSH])
			if water < 12 or land < 12:
				continue
			var coast_score = minf(water - pond, land) * 2.0 + sand * 5.0 + plants
			if water - pond > 16 and coast_score > scores.coast:
				scores.coast = coast_score
				best.coast = Vector2i(x, y)
			var pond_score = minf(pond, land) * 2.0 + plants
			if pond > 8 and pond_score > scores.pond:
				scores.pond = pond_score
				best.pond = Vector2i(x, y)
	return best
