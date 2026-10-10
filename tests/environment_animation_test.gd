extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("ENVIRONMENT: " + message)

func _settle() -> void:
	var deadline = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "renderer settles")

func _run() -> void:
	_check_art()
	_check_grass()
	if DisplayServer.get_name() == "headless":
		push_error("Environment animation checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://animation-pixels"
	check(DirAccess.make_dir_recursive_absolute(directory) == OK, "capture directory created")
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.volumetric_foliage = false
	renderer.foliage_lighting = false
	renderer.position = Vector2(16, 16)
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	var world = _fixture()
	var saved = world.snapshot()
	renderer.environmental_animation = false
	renderer.water_effects = false
	renderer.bind_world(world)
	await _settle()
	# Identify water from the preserved atlas, independently of the new palette.
	var authored = viewport.get_texture().get_image()
	var water_pixels = {}
	for y in range(544):
		for x in range(544):
			if authored.get_pixel(x, y) == renderer._visuals.water_color:
				water_pixels[Vector2i(x, y)] = true
	renderer.water_effects = true
	await process_frame
	RenderingServer.force_draw(false)
	var still = viewport.get_texture().get_image()
	still.convert(Image.FORMAT_RGBA8)
	var grass_pixels = _grass_motion_pixels(world)
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var meshes = {}
	for coords in renderer._cache:
		meshes[coords] = [renderer._cache[coords].ground.mesh, renderer._cache[coords].plants.mesh]
	renderer.environmental_animation = true
	var changed_water = 0
	var changed_plants = 0
	var changed_grass = 0
	var loop_start = PackedByteArray()
	for time in [0.0, 0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.5, 3.5, 4.5, 5.25]:
		renderer.set_animation_time(time)
		await process_frame
		RenderingServer.force_draw(false)
		var image = viewport.get_texture().get_image()
		image.convert(Image.FORMAT_RGBA8)
		if time == 0.0:
			loop_start = image.get_data()
		for y in range(544):
			for x in range(544):
				var point = Vector2i(x, y)
				if image.get_pixelv(point) == still.get_pixelv(point):
					continue
				var pixel = point - Vector2i(16, 16)
				if Rect2i(0, 0, 512, 512).has_point(pixel):
					if water_pixels.has(point):
						changed_water += 1
					elif Rect2i(29 * 8, 29 * 8, 6 * 8, 6 * 8).has_point(pixel) or Rect2i(23 * 8, 39 * 8, 20 * 8, 6 * 8).has_point(pixel):
						changed_plants += 1
					elif grass_pixels.has(pixel):
						changed_grass += 1
					else:
						check(false, "motion never alters bare land, bank silhouettes, stone structures or roads")
				else:
					check(false, "animation stays inside the map")
		# Fixed trunk pixels and complete soil rows retain their exact appearance.
		for cell in [Vector2i(31, 31), Vector2i(32, 31), Vector2i(31, 32), Vector2i(32, 32)]:
			for y in range(13, 15):
				for x in range(3, 5):
					var point = cell * 8 + Vector2i(x, y - 8) + Vector2i(16, 16)
					check(image.get_pixelv(point) == still.get_pixelv(point), "tree bases stay anchored at horizontal and vertical chunk seams")
		for y in [40, 43]:
			for x in range(24, 42):
				for row in range(3, 8):
					for column in range(8):
						var point = Vector2i(x * 8 + column + 16, y * 8 + row + 16)
						check(image.get_pixelv(point) == still.get_pixelv(point), "soil, crop roots and row caps do not move")
		if time == 0.5:
			image.save_png(directory.path_join("animated-fixture.png"))
	check(changed_water > 100 and changed_plants > 10 and changed_grass > 10, "water, anchored foliage and grass blades visibly animate")
	check(renderer.meshes_built == builds and get_node_count() == nodes, "animation never rebuilds meshes or adds per-plant nodes")
	for coords in meshes:
		check(meshes[coords] == [renderer._cache[coords].ground.mesh, renderer._cache[coords].plants.mesh], "GPU playback retains the same chunk meshes")
	check(world.snapshot() == saved, "animation changes no world, save or network data")
	renderer.set_animation_time(16.0)
	await process_frame
	RenderingServer.force_draw(false)
	var short_loop = viewport.get_texture().get_image()
	var loop_image = Image.create_from_data(544, 544, false, Image.FORMAT_RGBA8, loop_start)
	var foliage_changes = 0
	var water_changes = 0
	for y in range(544):
		for x in range(544):
			var point = Vector2i(x, y)
			if short_loop.get_pixelv(point) != loop_image.get_pixelv(point):
				if water_pixels.has(point):
					water_changes += 1
				else:
					foliage_changes += 1
	check(foliage_changes == 0 and water_changes > 100, "foliage keeps its sixteen-second cycle while water follows an independent longer flow")
	renderer.set_animation_time(WaterVisuals.CYCLE_SECONDS)
	await process_frame
	RenderingServer.force_draw(false)
	check(loop_start == viewport.get_texture().get_image().get_data(), "all environmental loops close at the shared long cycle")
	renderer.set_animation_time(1.25)
	await process_frame
	RenderingServer.force_draw(false)
	var before = viewport.get_texture().get_image().get_data()
	renderer.refresh()
	await _settle()
	check(before == viewport.get_texture().get_image().get_data(), "rebuilding animated chunks retains exact world-space phase and seam pixels")
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
		await _settle()
		before = viewport.get_texture().get_image().get_data()
		renderer.refresh()
		await _settle()
		check(before == viewport.get_texture().get_image().get_data(), "clipped foliage and shoreline poses retain phase at fractional zoom " + str(zoom))
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	renderer.environmental_animation = false
	await process_frame
	RenderingServer.force_draw(false)
	check(still.get_data() == viewport.get_texture().get_image().get_data(), "disabling motion restores every original pixel")
	print("ENVIRONMENT_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); water changes=", changed_water, " foliage changes=", changed_plants, " grass changes=", changed_grass)
	quit(0 if failures == 0 else 1)

func _grass_motion_pixels(world: WorldData) -> Dictionary:
	# The independent mask includes only pixels which actually differ among the
	# authored blade poses, and excludes every occupied road / structure cell.
	var mask = {}
	var visuals = renderer._visuals
	var atlas: Image = visuals.texture.get_image()
	for y in range(-1, world.map_size):
		for x in range(-1, world.map_size):
			var corners = 0
			for corner in range(4):
				var cell = Vector2i(x + corner % 2, y + corner / 2)
				corners |= int(visuals.terrain_is_land(world.get_cell(cell.x, cell.y, 0))) << corner
			var region = visuals.animation_region(visuals.terrain_region(corners, Vector2i(x, y)))
			if region.kind != EnvironmentAnimationAtlas.Kind.GRASS:
				continue
			for row in range(8):
				for column in range(8):
					var point = Vector2i(x * 8 + 4 + column, y * 8 + 4 + row)
					var cell = Vector2i(point.x / 8, point.y / 8)
					var occupied = false
					for layer in range(1, 5):
						occupied = occupied or world.get_cell(cell.x, cell.y, layer) >= 0
					if occupied:
						continue
					var texel = Vector2i(region.region.position) + Vector2i(column, row)
					for frame in range(1, 8):
						if atlas.get_pixelv(texel) != atlas.get_pixelv(texel + Vector2i(0, frame * 8)):
							mask[point] = true
	return mask

func _fixture() -> WorldData:
	var world = WorldData.new(64, 1)
	world.notifications_enabled = false
	for y in range(8, 56):
		for x in range(8, 56):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
	for y in range(10, 26):
		for x in range(28, 35):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER)
	for cell in [Vector2i(31, 31), Vector2i(32, 31), Vector2i(31, 32), Vector2i(32, 32)]:
		world.set_cell(cell.x, cell.y, 5, WorldTypes.Tile.TREE)
	world.set_cell(30, 33, 5, WorldTypes.Tile.BUSH)
	for y in [40, 43]:
		for x in range(24, 42):
			world.set_cell(x, y, 2, WorldTypes.Tile.TILLED_SOIL)
			if x != 32:
				world.set_cell(x, y, 5, WorldTypes.Tile.YOUNG_CROPS if y == 40 else WorldTypes.Tile.RIPE_CROPS)
	for x in range(14, 51):
		world.set_cell(x, 49, 1, WorldTypes.Tile.STONE_ROAD)
	world.set_cell(42, 33, 2, WorldTypes.Tile.CLEAN_FLOOR)
	return world

func _check_art() -> void:
	var original: Image = load("res://asset/Tiles.png").get_image()
	for record in [["tree-wind", Rect2i(80, 24, 8, 16), 9], ["bush-wind", Rect2i(96, 24, 8, 8), 4]]:
		var sheet: Image = load("res://asset/animations/" + record[0] + ".png").get_image()
		var rect: Rect2i = record[1]
		check(sheet.get_size() == Vector2i(10, rect.size.y * 8), "foliage strips contain eight padded native-size frames")
		for y in range(rect.size.y):
			for x in range(8):
				check(_same_art_pixel(sheet.get_pixel(x + 1, y), original.get_pixelv(rect.position + Vector2i(x, y))), "rest pose preserves every original visible foliage pixel")
		for frame in range(8):
			for y in range(record[2], rect.size.y):
				for x in range(8):
					check(_same_art_pixel(sheet.get_pixel(x + 1, frame * rect.size.y + y), original.get_pixelv(rect.position + Vector2i(x, y))), "cleaned trunks and bases survive every drawn pose")
	var water: Image = load("res://asset/animations/water-ripples.png").get_image()
	check(water.get_size() == Vector2i(256, 128), "water atlas contains eight 64-pixel frames")
	var colors = [Color.TRANSPARENT, Color("486d65"), Color("658b7e"), Color("89a58b")]
	for y in range(128):
		for x in range(256):
			var color = water.get_pixel(x, y)
			check(color.a == 0.0 or color in colors, "ripple art uses binary alpha and an exact muted palette")
			if x % 64 < 3 or x % 64 >= 61 or y % 64 < 3 or y % 64 >= 61:
				check(color.a == 0.0, "ripple borders stay empty for independently phased water patches")
	for stage in range(1, 3):
		var sheet: Image = load("res://asset/animations/" + ("young" if stage == 1 else "ripe") + "-crops-wind.png").get_image()
		for section in range(4):
			for y in range(8):
				for x in range(8):
					var expected = original.get_pixel(80 + section * 8 + x, stage * 8 + y)
					if expected.to_rgba32() == original.get_pixel(0, 0).to_rgba32():
						expected = Color.TRANSPARENT
					check(_same_art_pixel(sheet.get_pixel(section * 10 + x + 1, y), expected), "every crop section retains its original rest art")
					if y >= 3:
						for frame in range(8):
							check(_same_art_pixel(sheet.get_pixel(section * 10 + x + 1, frame * 8 + y), expected), "crop soil, roots and caps remain fixed in every pose")

func _same_art_pixel(a: Color, b: Color) -> bool:
	# Imported PNGs may extrude hidden RGB into alpha-zero border pixels.
	return (a.a == 0.0 and b.a == 0.0) or a.to_rgba32() == b.to_rgba32()

func _check_grass() -> void:
	var ground = Color("6b7b39")
	var pixels = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	pixels.fill(ground)
	for y in range(3, 6):
		pixels.set_pixel(3, y, Color("3a5339"))
	for y in range(1, 3):
		pixels.set_pixel(5, y, Color("a5ab37"))
	pixels.set_pixel(7, 1, Color("8b7f5c"))
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/animations/foliage-poses.json")).grass
	var strip = EnvironmentAnimationAtlas._grass_strip(pixels, ground, plan)
	check(strip != null, "grass blades receive native pixel poses")
	if strip == null:
		return
	for frame in range(8):
		check(strip.get_pixel(3, frame * 8 + 5) == Color("3a5339"), "grass roots stay fixed")
		check(strip.get_pixel(7, frame * 8 + 1) == Color("8b7f5c"), "rocks and unrelated terrain pixels stay untouched")
	check(strip.get_pixel(2, 2 * 8 + 3) == Color("3a5339") and strip.get_pixel(4, 6 * 8 + 3) == Color("3a5339"), "blade tips bend by precisely one native pixel")
	check(strip.get_pixel(4, 2 * 8 + 1) == Color("a5ab37") and strip.get_pixel(5, 2 * 8 + 2) == Color("a5ab37"), "short two-pixel blades bend with a fixed root")
