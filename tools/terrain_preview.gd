extends SceneTree

# Development-only contact sheet, using the production renderer and original
# atlas. Run with a graphical Godot instance, followed by -- <output-directory>.
const SEEDS = [12345, 42, 1, 99]

func _initialize():
	call_deferred("_run")

func _wait_for_view(renderer: WorldRenderer) -> bool:
	var deadline = Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			return true
	return false

func _run():
	if DisplayServer.get_name() == "headless":
		push_error("Terrain previews require a graphical renderer.")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://terrain-previews"
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_error("Cannot create preview directory")
		quit(1)
		return
	var viewport = SubViewport.new()
	viewport.size = Vector2i(1024, 1024)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display = TextureRect.new()
	display.texture = viewport.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	root.add_child(display)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	var label = Label.new()
	label.position = Vector2(16, 12)
	label.add_theme_font_size_override("font_size", 24)
	viewport.add_child(label)
	var gallery = Image.create(2080, 2080, false, Image.FORMAT_RGB8)
	gallery.fill(Color("#19212a"))
	var farms_gallery = Image.create(2080, 2080, false, Image.FORMAT_RGB8)
	farms_gallery.fill(Color("#19212a"))
	var ruins_gallery = Image.create(2080, 2080, false, Image.FORMAT_RGB8)
	ruins_gallery.fill(Color("#19212a"))
	for index in range(SEEDS.size()):
		var world = WorldData.new(256, SEEDS[index])
		var generator = TerrainGenerator.new()
		if generator.generate(world) != OK:
			quit(1)
			return
		renderer.position = Vector2.ZERO
		renderer.scale = Vector2(0.5, 0.5)
		label.text = "Seed %d" % SEEDS[index]
		renderer.bind_world(world)
		if not await _wait_for_view(renderer):
			push_error("Terrain preview did not finish streaming")
			quit(1)
			return
		RenderingServer.force_draw(false)
		var image = viewport.get_texture().get_image()
		if image.save_png(directory.path_join("seed-%d.png" % SEEDS[index])) != OK:
			quit(1)
			return
		image.convert(Image.FORMAT_RGB8)
		gallery.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(index % 2, index / 2) * 1056)
		print("TERRAIN_PREVIEW: seed=", SEEDS[index], " islands=", generator.report.islands, " soil=", generator.report.soil, " ruins=", generator.report.ruins, " paths=", generator.report.paths, " timings=", generator.report.timings_ms)
		renderer.scale = Vector2.ONE * 3.0
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(_mud_focus(world)) * WorldTypes.CELL_SIZE * 3.0
		label.text = "Seed %d — muddy banks" % SEEDS[index]
		if not await _wait_for_view(renderer):
			quit(1)
			return
		RenderingServer.force_draw(false)
		if viewport.get_texture().get_image().save_png(directory.path_join("mud-detail-%d.png" % SEEDS[index])) != OK:
			quit(1)
			return
		if not generator.report.ruins.is_empty():
			var bounds: Rect2i = generator.report.ruins[0].bounds
			var padded_size = (bounds.size + Vector2i.ONE * 24) * WorldTypes.CELL_SIZE
			var zoom = minf(2.0, minf(viewport.size.x / float(padded_size.x), viewport.size.y / float(padded_size.y)))
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(viewport.size) * 0.5 - Vector2(bounds.get_center()) * WorldTypes.CELL_SIZE * zoom
			label.text = "Seed %d — abandoned %s" % [SEEDS[index], generator.report.ruins[0].blueprint]
			if not await _wait_for_view(renderer):
				quit(1)
				return
			RenderingServer.force_draw(false)
			var detail = viewport.get_texture().get_image()
			if detail.save_png(directory.path_join("ruin-detail-%d.png" % SEEDS[index])) != OK:
				quit(1)
				return
			if index == 0 and detail.save_png(directory.path_join("ruin-detail.png")) != OK:
				quit(1)
				return
			detail.convert(Image.FORMAT_RGB8)
			ruins_gallery.blit_rect(detail, Rect2i(Vector2i.ZERO, detail.get_size()), Vector2i(index % 2, index / 2) * 1056)
		if not generator.report.paths.connections.is_empty():
			var bounds: Rect2i = generator.report.paths.connections[0].bounds
			for connection in generator.report.paths.connections:
				bounds = bounds.merge(connection.bounds).merge(generator.report.ruins[connection.from].bounds).merge(generator.report.ruins[connection.to].bounds)
			var padded_size = (bounds.size + Vector2i.ONE * 24) * WorldTypes.CELL_SIZE
			var zoom = minf(2.0, minf(viewport.size.x / float(padded_size.x), viewport.size.y / float(padded_size.y)))
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(viewport.size) * 0.5 - Vector2(bounds.get_center()) * WorldTypes.CELL_SIZE * zoom
			label.text = "Seed %d — roads between abandoned sites" % SEEDS[index]
			if not await _wait_for_view(renderer):
				quit(1)
				return
			RenderingServer.force_draw(false)
			if viewport.get_texture().get_image().save_png(directory.path_join("road-network-%d.png" % SEEDS[index])) != OK:
				quit(1)
				return
		if not generator.report.paths.bridges.is_empty():
			var span: Dictionary = generator.report.paths.bridges[0]
			var center = (Vector2(span.start) + Vector2(span.end) + Vector2.ONE) * 0.5
			renderer.scale = Vector2.ONE * 4.0
			renderer.position = Vector2(viewport.size) * 0.5 - center * WorldTypes.CELL_SIZE * 4.0
			label.text = "Seed %d — bridge between islands" % SEEDS[index]
			if not await _wait_for_view(renderer):
				quit(1)
				return
			RenderingServer.force_draw(false)
			if viewport.get_texture().get_image().save_png(directory.path_join("bridge-detail-%d.png" % SEEDS[index])) != OK:
				quit(1)
				return
		if not generator.report.farms.sites.is_empty():
			var farm: Dictionary = generator.report.farms.sites[0]
			var bounds: Rect2i = farm.bounds.merge(generator.report.ruins[farm.site].bounds)
			for pos in farm.access:
				bounds = bounds.expand(pos)
			var pixels = (bounds.size + Vector2i.ONE * 10) * WorldTypes.CELL_SIZE
			var zoom = minf(3.0, minf(viewport.size.x / float(pixels.x), viewport.size.y / float(pixels.y)))
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(viewport.size) * 0.5 - Vector2(bounds.get_center()) * WorldTypes.CELL_SIZE * zoom
			label.text = "Seed %d — %s" % [SEEDS[index], farm.shape.replace("_", " ")]
			if not await _wait_for_view(renderer):
				quit(1)
				return
			RenderingServer.force_draw(false)
			var detail = viewport.get_texture().get_image()
			if detail.save_png(directory.path_join("farm-detail-%d.png" % SEEDS[index])) != OK:
				quit(1)
				return
			detail.convert(Image.FORMAT_RGB8)
			farms_gallery.blit_rect(detail, Rect2i(Vector2i.ZERO, detail.get_size()), Vector2i(index % 2, index / 2) * 1056)
			print("FARM_PREVIEW: seed=", SEEDS[index], " farms=", generator.report.farms.sites.size(), " cells=", generator.report.farms.soil_cells, " crops=", generator.report.farms.crop_cells, " fences=", generator.report.farms.fence_cells)
	if gallery.save_png(directory.path_join("terrain-gallery.png")) != OK:
		quit(1)
		return
	if farms_gallery.save_png(directory.path_join("farms-gallery.png")) != OK:
		quit(1)
		return
	if ruins_gallery.save_png(directory.path_join("ruins-gallery.png")) != OK:
		quit(1)
		return
	if not await _layout_gallery(directory, viewport, renderer, label):
		quit(1)
		return
	print("TERRAIN_PREVIEW_RESULT: PASS; ", ProjectSettings.globalize_path(directory))
	quit()

func _layout_gallery(directory: String, viewport: SubViewport, renderer: WorldRenderer, label: Label) -> bool:
	# Controlled examples make every supported silhouette reviewable, even when
	# the four generated seeds don't select every layout family.
	var plans = RuinBlueprints.large(1)
	var ruins = Image.create(3136, 2080, false, Image.FORMAT_RGB8)
	ruins.fill(Color("#19212a"))
	for index in range(plans.size()):
		var fixture = _layout_fixture(77 + index)
		var dimensions = Vector2i(plans[index].rows[0].length(), plans[index].rows.size())
		var bounds = Rect2i(Vector2i(64, 64) - dimensions / 2, dimensions)
		var rng = RandomNumberGenerator.new()
		rng.seed = 77 + index
		RuinsPass.new()._stamp(fixture.world, plans[index], bounds, 0, rng)
		fixture.context.ruins.append({"bounds": bounds})
		VegetationPass.new().generate(fixture.world, fixture.context)
		var detail = await _layout_detail(viewport, renderer, label, fixture.world, bounds, plans[index].id.replace("_", " "))
		if detail == null or detail.save_png(directory.path_join("layout-%s.png" % plans[index].id)) != OK:
			return false
		detail.convert(Image.FORMAT_RGB8)
		ruins.blit_rect(detail, Rect2i(Vector2i.ZERO, detail.get_size()), Vector2i(index % 3, index / 3) * 1056)
	if ruins.save_png(directory.path_join("ruin-layouts.png")) != OK:
		return false
	var farms = Image.create(2080, 2080, false, Image.FORMAT_RGB8)
	farms.fill(Color("#19212a"))
	for style in range(FarmLayouts.NAMES.size()):
		var fixture = _layout_fixture(51 + style)
		var layout = FarmLayouts.compose(Vector2i(26, 17), style)
		var bounds = Rect2i(Vector2i(51, 55), layout.size)
		var entrance = FarmLayouts.gate(layout, Vector2i(-30, 8))
		var cultivation = FarmLayouts.cultivation(layout, entrance)
		var gate = {"position": bounds.position + entrance.position, "direction": entrance.direction}
		var rng = RandomNumberGenerator.new()
		rng.seed = 51 + style
		fixture.context.cultivated.resize(fixture.context.land.size())
		FarmsPass.new()._stamp(fixture.world, fixture.context, bounds, gate, 0, rng, layout, cultivation)
		for distance in range(4):
			var pos: Vector2i = gate.position + gate.direction * distance
			fixture.world.set_cell(pos.x, pos.y, WorldTypes.Layer.PATH, WorldTypes.Tile.DIRT_ROAD)
		VegetationPass.new().generate(fixture.world, fixture.context)
		var detail = await _layout_detail(viewport, renderer, label, fixture.world, bounds, layout.shape.replace("_", " "))
		if detail == null or detail.save_png(directory.path_join("layout-%s.png" % layout.shape)) != OK:
			return false
		detail.convert(Image.FORMAT_RGB8)
		farms.blit_rect(detail, Rect2i(Vector2i.ZERO, detail.get_size()), Vector2i(style % 2, style / 2) * 1056)
	return farms.save_png(directory.path_join("farm-layouts.png")) == OK

func _layout_fixture(seed_value: int) -> Dictionary:
	var world = WorldData.new(128, seed_value)
	world.notifications_enabled = false
	for y in range(4):
		for x in range(4):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, TerrainGenerationProfile.new())
	context.land.fill(1)
	context.find_islands()
	return {"world": world, "context": context}

func _layout_detail(viewport: SubViewport, renderer: WorldRenderer, label: Label, world: WorldData, bounds: Rect2i, title: String) -> Image:
	var pixels = (bounds.size + Vector2i.ONE * 12) * WorldTypes.CELL_SIZE
	var zoom = minf(3.0, minf(viewport.size.x / float(pixels.x), viewport.size.y / float(pixels.y)))
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(viewport.size) * 0.5 - Vector2(bounds.get_center()) * WorldTypes.CELL_SIZE * zoom
	label.text = title.capitalize()
	renderer.bind_world(world)
	if not await _wait_for_view(renderer):
		return null
	RenderingServer.force_draw(false)
	return viewport.get_texture().get_image()

func _mud_focus(world: WorldData) -> Vector2i:
	var blocks = {}
	for y in range(world.map_size):
		for x in range(world.map_size):
			var block = Vector2i(x / 16, y / 16)
			if not blocks.has(block):
				blocks[block] = {"mud": 0, "water": 0}
			var tile = world.get_cell(x, y, 0)
			blocks[block].mud += int(tile == WorldTypes.Tile.MUD)
			blocks[block].water += int(tile == WorldTypes.Tile.WATER)
	var best = Vector2i.ZERO
	var score = -1
	for block in blocks:
		if blocks[block].water > 0 and blocks[block].mud > score:
			best = block
			score = blocks[block].mud
	return best * 16 + Vector2i(8, 8)
