extends SceneTree

# A diagnostic geographic chart sampled from the production height fields.
# It does not recolor or replace any in-game water artwork.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/bathymetry"
	DirAccess.make_dir_recursive_absolute(directory)
	var seed_value = 12345
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
	var extent = Vector2i(WorldRegionPlanner.REACH * 2, roundi(WorldRegionPlanner.REACH * 2 * 0.73))
	var area = Rect2i(arch.center - extent, extent * 2)
	var detail = Rect2i(arch.center - extent / 2, extent)
	var current = OceanElevation.new(seed_value, [arch])
	var canvas = Chart.new()
	canvas.overview_size = area.size
	canvas.detail_size = detail.size
	canvas.overview = ImageTexture.create_from_image(_map(area, seed_value))
	canvas.detail = ImageTexture.create_from_image(_map(detail, seed_value))
	for index in range(701):
		var point = Vector2i(area.position.x + index * area.size.x / 700, arch.islands[0].center.y)
		canvas.section.append(current.seabed(point))
	var view = SubViewport.new()
	view.size = Vector2i(1500, 1080)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(canvas)
	for frame in range(4):
		await process_frame
	RenderingServer.force_draw(false)
	var error = view.get_texture().get_image().save_png(directory.path_join("bathymetry.png"))
	print("BATHYMETRY_PREVIEW: ", "PASS" if error == OK else "FAIL", "; ", ProjectSettings.globalize_path(directory))
	quit(0 if error == OK else 1)

func _map(area: Rect2i, seed_value: int) -> Image:
	var pixels = Vector2i(512, 374)
	var stride = maxi(1, ceili(maxf(area.size.x / float(pixels.x), area.size.y / float(pixels.y))))
	var size = (area.size - Vector2i.ONE) / stride + Vector2i.ONE
	var profile = TerrainGenerationProfile.new()
	var regions = WorldRegions.query(area, seed_value, profile)
	var heights: PackedFloat32Array = WorldEnvironmentSampler.sample(area.position, size, seed_value, profile, regions, stride).heights
	var image = Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in range(size.y):
		for x in range(size.x):
			var height = heights[y * size.x + x]
			var color = _color(height)
			if height < 0.0 and x > 0 and y > 0:
				var band = floori(-height / 100.0)
				if band != floori(-heights[y * size.x + x - 1] / 100.0) or band != floori(-heights[(y - 1) * size.x + x] / 100.0):
					color = color.lightened(0.10)
			image.set_pixel(x, y, color)
	image.resize(pixels.x, pixels.y, Image.INTERPOLATE_NEAREST)
	return image

func _color(height: float) -> Color:
	if height > 0.0:
		return Color("b6ba72")
	var depth = -height
	var stops = [[0.0, Color("b7d6bc")], [100.0, Color("70ada5")], [400.0, Color("428586")], [900.0, Color("315e73")], [1400.0, Color("263d5d")], [2100.0, Color("19253e")]]
	for index in range(stops.size() - 1):
		if depth <= stops[index + 1][0]:
			var t = inverse_lerp(stops[index][0], stops[index + 1][0], depth)
			return stops[index][1].lerp(stops[index + 1][1], t)
	return stops.back()[1]

class Chart:
	extends Node2D
	var overview_size: Vector2i
	var detail_size: Vector2i
	var overview: Texture2D
	var detail: Texture2D
	var section = PackedFloat32Array()

	func text_at(point: Vector2, text: String, size: int = 18, color: Color = Color("273c39")) -> void:
		draw_string(ThemeDB.fallback_font, point, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

	func _draw() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		draw_rect(Rect2(0, 0, 1500, 1080), Color("eee9db"))
		text_at(Vector2(40, 52), "An ocean with a landscape beneath it", 32)
		text_at(Vector2(40, 86), "Seed 12345 / Shared depth scale and 100-unit contours", 18)
		for index in range(2):
			var origin = Vector2(40 + index * 735, 142)
			var dimensions = overview_size if index == 0 else detail_size
			text_at(origin, ("Regional ocean" if index == 0 else "Home archipelago") + " / %d x %d cells" % [dimensions.x, dimensions.y], 20)
			var rect = Rect2(origin + Vector2(0, 18), Vector2(685, 500))
			draw_texture_rect(overview if index == 0 else detail, rect, false)
			draw_rect(rect, Color("84978a"), false, 1.0)
			var legend = [Color("b7d6bc"), Color("70ada5"), Color("428586"), Color("315e73"), Color("263d5d"), Color("19253e")]
			for stop in range(6):
				draw_rect(Rect2(origin + Vector2(stop * 100, 538), Vector2(100, 14)), legend[stop])
			text_at(origin + Vector2(0, 580), "Shallow coast", 17)
			text_at(origin + Vector2(500, 580), "Deep ocean", 17)
		var graph = Rect2(90, 800, 1320, 210)
		text_at(Vector2(40, 776), "Seabed transect through the home cluster", 22)
		for depth in [0, 500, 1000, 1500, 2000]:
			var y = graph.position.y + depth / 2200.0 * graph.size.y
			draw_line(Vector2(graph.position.x, y), Vector2(graph.end.x, y), Color("d2d6c8"), 1.0)
			text_at(Vector2(40, y + 6), str(depth), 16)
		var points = PackedVector2Array()
		for index in range(section.size()):
			points.append(graph.position + Vector2(index / 700.0 * graph.size.x, -section[index] / 2200.0 * graph.size.y))
		draw_polyline(points, Color("326f79"), 2.0, true)
		text_at(Vector2(40, 1054), "Geographic diagnostic in world height units. In-game water uses restrained pixel depth and wave effects.", 17)
