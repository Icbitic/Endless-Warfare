extends SceneTree

var seed_value = 12345

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	Engine.max_fps = 60
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/ocean/elevation"
	seed_value = int(args[1]) if args.size() > 1 else 12345
	if DisplayServer.get_name() == "headless" and (args.has("--birds-eye") or args.has("--silhouettes-only") or args.has("--gallery-only")):
		push_error("Bird's-eye previews require a native renderer for labels and authored artwork")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(directory)
	if args.has("--gallery-only"):
		await _cluster_gallery(directory)
		quit(0)
		return
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
	var extent = arch.bounds
	if not args.has("--closeups") and not args.has("--birds-eye") and not args.has("--silhouettes-only"):
		_chart(extent, 1024).save_png(directory.path_join("archipelago.png"))
		_chart(Rect2i(-40000, -40000, 80000, 80000), 768).save_png(directory.path_join("ocean.png"))
	var profile = TerrainGenerationProfile.new()
	var first: Dictionary = arch.islands[0]
	var source = OceanTerrain.generate_island(first, seed_value, profile, ContentCatalog.built_in())
	if args.has("--silhouettes-only"):
		await _silhouettes(directory)
		quit(0)
		return
	var image = Image.create(source.world.map_size, source.world.map_size, false, Image.FORMAT_RGB8)
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var height: float = source.heights[y * image.get_width() + x]
			var tile = source.world.get_cell(x, y, 0)
			var color = _color(height)
			if tile == WorldTypes.Tile.SAND:
				color = Color("e8cc8c") if tile == WorldTypes.Tile.SAND else Color("bba77a")
			elif tile == WorldTypes.Tile.MUD:
				color = Color("82724e")
			elif source.world.has_cell(x, y, 5):
				color = color.darkened(0.18)
			if source.world.has_cell(x, y, 2):
				color = Color("b4afa2")
			if source.world.has_cell(x, y, 4):
				color = Color("444451")
			image.set_pixel(x, y, color)
	image.resize(1024, 1024, Image.INTERPOLATE_NEAREST)
	image.save_png(directory.path_join("home-island.png"))
	var file = FileAccess.open(directory.path_join("layout.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"seed": seed_value, "archipelago": arch.id,
		"groups": arch.get("groups", []).map(func(group): return {"id": group.id, "islands": group.islands.size()}),
		"landforms": arch.landforms.map(func(recipe): return {"id": recipe.id, "center": [recipe.center.x, recipe.center.y], "radius": recipe.radius, "habitable": recipe.habitable, "group": recipe.get("group", "outlying")})}, "\t"))
	file.close()
	if args.has("--birds-eye"):
		await _birds_eye(directory, arch)
		await _cluster_gallery(directory)
		await _silhouettes(directory)
	if DisplayServer.get_name() != "headless":
		await _closeups(directory, first, source, args.has("--birds-eye"))
	print("INFINITE_PREVIEW: ", directory)
	quit(0)

func _chart(area: Rect2i, resolution: int) -> Image:
	var profile = TerrainGenerationProfile.new()
	var regions = WorldRegions.query(area, seed_value, profile)
	var stride = maxi(1, ceili(maxf(area.size.x, area.size.y) / resolution))
	var size = (area.size - Vector2i.ONE) / stride + Vector2i.ONE
	var heights: PackedFloat32Array = WorldEnvironmentSampler.sample(area.position, size, seed_value, profile, regions, stride).heights
	var image = Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in range(size.y):
		for x in range(size.x):
			image.set_pixel(x, y, _color(heights[y * size.x + x]))
	image.resize(resolution, resolution, Image.INTERPOLATE_NEAREST)
	return image

func _color(height: float) -> Color:
	if height > 0.0:
		return Color("7b9848").lerp(Color("a0ac68"), minf(height / 250.0, 0.4))
	var depth = -height
	var shelf = floorf(clampf(depth / 110.0, 0.0, 1.0) * 12.0) / 12.0
	var basin = floorf(clampf((depth - 90.0) / 480.0, 0.0, 1.0) * 12.0) / 12.0
	return Color(0.43, 0.67, 0.59).lerp(Color(0.28, 0.49, 0.49), shelf).lerp(Color(0.13, 0.25, 0.36), basin)

func _closeups(directory: String, first: Dictionary, source: Dictionary, whole_island: bool = false) -> void:
	var viewport = SubViewport.new()
	viewport.size = Vector2i(1024, 768)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.max_cached_chunks = 256 if whole_island else 96
	renderer.max_active_chunks = renderer.max_cached_chunks
	viewport.add_child(renderer)
	var world = WorldData.new(0, seed_value)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": TerrainGenerationProfile.new().snapshot(),
		"start": [first.center.x, first.center.y], "streaming": ProceduralTerrain.descriptor()}
	renderer.bind_world(world)
	var coast = source.report.islands[0].bounds.position
	var target = Vector2i(source.world.map_size / 2 + first.radius / 2, source.world.map_size / 2)
	var distance = INF
	for y in range(source.world.map_size):
		for x in range(source.world.map_size):
			if source.world.get_cell(x, y, 0) == WorldTypes.Tile.SAND and Vector2i(x, y).distance_squared_to(target) < distance:
				coast = Vector2i(x, y)
				distance = coast.distance_squared_to(target)
	var focuses = [{"name": "landscape", "cell": first.center}, {"name": "coast", "cell": first.bounds.position + coast}]
	if whole_island:
		var shape: Rect2i = source.report.islands[0].bounds.grow(16)
		var level = minf(viewport.size.x / float(shape.size.x * 8), viewport.size.y / float(shape.size.y * 8))
		focuses.append({"name": "island-overview", "cell": first.bounds.position + shape.get_center(), "zoom": level})
	for focus in focuses:
		renderer.scale = Vector2.ONE * focus.get("zoom", 1.0)
		renderer.set_origin(WorldData.chunk_at(focus.cell) * 32)
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(focus.cell - renderer.cell_origin) * WorldTypes.CELL_SIZE * renderer.scale
		materialize_view(world, renderer.streaming_cell_rect().grow(WorldTypes.CHUNK_SIZE))
		renderer._process(0.0)
		await process_frame
		var deadline = Time.get_ticks_msec() + 90000
		while (not renderer.is_idle()) and Time.get_ticks_msec() < deadline:
			await process_frame
		if not renderer.is_idle():
			push_error("Ocean preview failed to settle")
			quit(1)
			return
		print("INFINITE_CLOSEUP ", focus.name, ": ", {"origin": renderer.cell_origin, "visible": renderer.visible_cell_rect(), "terrain_chunks": world.chunks.size(), "active": renderer.active_chunks.size(), "desired": renderer._desired.size(), "foliage_rect": renderer._foliage_pass._last_rect})
		# Wait for the resized 3D viewport as well as the parent composite.
		for _frame in range(4):
			await process_frame
		# Occluded macOS windows may suspend automatic drawing. Capture a full
		# frame explicitly instead of waiting for a callback that may never fire.
		RenderingServer.force_draw(false)
		if focus.name == "island-overview":
			var spatial = renderer._foliage_pass.viewport.get_texture().get_image()
			if spatial.get_pixel(spatial.get_width() / 2, spatial.get_height() - 8).a < 0.99:
				push_error("Whole-island preview contains clipped ground")
				quit(1)
				return
		viewport.get_texture().get_image().save_png(directory.path_join(focus.name + ".png"))

func _birds_eye(directory: String, selected: Dictionary) -> void:
	var graph_size = Vector2i(1472, 792)
	var broad = Rect2i(-40000, -25000, 80000, 50000)
	var local: Rect2i = selected.islands[0].bounds
	for recipe in selected.islands:
		local = local.merge(recipe.bounds)
	local = local.grow(256)
	var core = _group_bounds(selected, selected.groups[0].id).grow(128)
	for view in [{"name": "ocean-overview", "title": "A vast ocean, many archipelagos", "area": broad, "bar": 10000},
		{"name": "archipelago-overview", "title": "Inside the starting archipelago", "area": local, "bar": 1000},
		{"name": "cluster-overview", "title": "A closer look at one island cluster", "area": core, "bar": 250, "group": selected.groups[0].id}]:
		var area = _fit_chart(view.area, graph_size)
		var arches = ArchipelagoAtlas.query(area, seed_value)
		var canvas = ChartCanvas.new()
		canvas.title = view.title
		canvas.area = area
		canvas.seed_number = seed_value
		canvas.arches = arches
		canvas.selected = selected
		canvas.scale_cells = view.bar
		canvas.overview = view.name == "ocean-overview"
		canvas.focus_group = view.get("group", "")
		canvas.land = ImageTexture.create_from_image(_land_chart(area, graph_size, arches, seed_value))
		await _capture_canvas(canvas, directory.path_join(view.name + ".png"))
		print("INFINITE_BIRDS_EYE ", view.name, ": cells=", area.size, "; archipelagos=", arches.size())
	print("INFINITE_CLUSTER_LAYOUT: islands=", selected.islands.size(), "; groups=", selected.groups.map(func(group): return group.islands.size()))

func _group_bounds(arch: Dictionary, id: String) -> Rect2i:
	var bounds = Rect2i()
	for recipe in arch.landforms:
		if recipe.get("group", "") == id:
			bounds = recipe.bounds if not bounds.has_area() else bounds.merge(recipe.bounds)
	return bounds

func _fit_chart(area: Rect2i, pixels: Vector2i) -> Rect2i:
	var units = maxf(area.size.x / float(pixels.x), area.size.y / float(pixels.y))
	var size = Vector2i((Vector2(pixels) * units).ceil())
	return Rect2i(area.get_center() - size / 2, size)

func _silhouettes(directory: String) -> void:
	var canvas = SilhouetteCanvas.new()
	var water = (load("res://asset/Tiles.png") as Texture2D).get_image().get_pixel(64, 24)
	canvas.water = water
	for number in [1, 42, 12345, 7777, 934095, 8675309]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, number)
		var feature = OceanTerrain.generate_island(arch.islands[0], number, TerrainGenerationProfile.new(), ContentCatalog.built_in())
		var world: WorldData = feature.world
		var image = Image.create(world.map_size, world.map_size, false, Image.FORMAT_RGB8)
		image.fill(water)
		for y in range(world.map_size):
			for x in range(world.map_size):
				var tile = world.get_cell(x, y, 0)
				if tile == WorldTypes.Tile.WATER:
					continue
				var color = _color(feature.heights[y * world.map_size + x])
				if tile == WorldTypes.Tile.SAND:
					color = Color("e8cc8c") if tile == WorldTypes.Tile.SAND else Color("bba77a")
				image.set_pixel(x, y, color)
		var shape: Rect2i = feature.report.islands[0].bounds
		canvas.samples.append({"seed": number, "cells": feature.report.land_cells, "size": shape.size,
			"texture": ImageTexture.create_from_image(image.get_region(shape.grow(12).intersection(Rect2i(0, 0, world.map_size, world.map_size))))})
	await _capture_canvas(canvas, directory.path_join("island-silhouettes.png"))
	print("INFINITE_SILHOUETTES: 6 complete generated islands")

func _cluster_gallery(directory: String) -> void:
	var canvas = SilhouetteCanvas.new()
	canvas.water = (load("res://asset/Tiles.png") as Texture2D).get_image().get_pixel(64, 24)
	canvas.title = "Natural groupings of islands"
	canvas.description = "Six seeds   |   Larger islands, richer local groups and varied branching shapes"
	canvas.footnote = "Finished coastlines and pools. Each grouping is fitted separately; dimensions show its actual world scale."
	var samples = []
	for number in [1, 42, 12345, 991, 19281, 30847]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, number)
		var area: Rect2i = arch.islands[0].bounds
		for recipe in arch.landforms:
			area = area.merge(recipe.bounds)
		area = _fit_chart(area.grow(96), Vector2i(472, 352))
		var statistics = {"seed": number, "islands": arch.landforms.size(), "groups": arch.groups.size()}
		canvas.samples.append({"seed": number, "islands": arch.landforms.size(), "groups": arch.groups.size(), "size": area.size,
			"texture": ImageTexture.create_from_image(_land_chart(area, Vector2i(472, 352), [arch], number, statistics))})
		samples.append(statistics)
		print("CLUSTER_GALLERY_SAMPLE: ", JSON.stringify(statistics))
		await process_frame
	var file = FileAccess.open(directory.path_join("gallery.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"generator_version": TerrainGenerationProfile.VERSION, "samples": samples}, "\t"))
	file.close()
	await _capture_canvas(canvas, directory.path_join("archipelago-gallery.png"))
	print("INFINITE_CLUSTER_GALLERY: 6 complete island groupings")

func _capture_canvas(canvas: Node2D, path: String) -> void:
	var viewport = SubViewport.new()
	viewport.size = Vector2i(1600, 1100)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(canvas)
	await process_frame
	await process_frame
	RenderingServer.force_draw(false)
	viewport.get_texture().get_image().save_png(path)
	viewport.queue_free()
	await process_frame

func _land_chart(area: Rect2i, pixels: Vector2i, arches: Array, number: int, statistics: Dictionary = {}) -> Image:
	# Sample production elevation only at island pixels. Empty ocean needs no
	# terrain allocation, so a wide chart stays cheap and tiny islets are visible.
	var image = Image.create(pixels.x, pixels.y, false, Image.FORMAT_RGB8)
	var atlas: Texture2D = load("res://asset/Tiles.png")
	image.fill(atlas.get_image().get_pixel(64, 24))
	var profile = TerrainGenerationProfile.new()
	var land_cells = 0
	var radius_sum = 0.0
	var count = 0
	var scale = Vector2(pixels) / Vector2(area.size)
	for arch in arches:
		for recipe in arch.landforms:
			var first = Vector2i((Vector2(recipe.bounds.position - area.position) * scale).floor()).max(Vector2i.ZERO)
			var last = Vector2i((Vector2(recipe.bounds.end - area.position) * scale).ceil()).min(pixels)
			if first.x >= last.x or first.y >= last.y:
				continue
			var geometry = IslandGeometry.baseline(recipe, number, profile, arch)
			var heights: PackedFloat32Array = geometry.heights
			land_cells += geometry.land_cells
			radius_sum += recipe.radius
			count += 1
			var painted = false
			for y in range(first.y, last.y):
				for x in range(first.x, last.x):
					var cell = area.position + Vector2i(((Vector2(x, y) + Vector2.ONE * 0.5) / scale).floor())
					if not recipe.bounds.has_point(cell):
						continue
					var local: Vector2i = cell - recipe.bounds.position
					var height = heights[local.y * recipe.bounds.size.x + local.x]
					if height > 0.0:
						image.set_pixel(x, y, _color(height))
						painted = true
			if not painted and recipe.radius * scale.x < 1.0 and area.has_point(recipe.center):
				image.set_pixelv(Vector2i(Vector2(recipe.center - area.position) * scale), Color("7b9848"))
	statistics.land_cells = land_cells
	statistics.mean_land_cells = float(land_cells) / maxi(1, count)
	statistics.mean_radius = radius_sum / maxi(1, count)
	return image

class ChartCanvas:
	extends Node2D
	var title: String
	var area: Rect2i
	var seed_number: int
	var land: Texture2D
	var arches: Array
	var selected: Dictionary
	var scale_cells: int
	var overview: bool
	var focus_group: String
	var graph = Rect2(64, 142, 1472, 792)

	func _point(cell: Vector2i) -> Vector2:
		return graph.position + Vector2(cell - area.position) / Vector2(area.size) * graph.size

	func _text(point: Vector2, value: String, size: int = 20, color: Color = Color("273c39")) -> void:
		draw_string(ThemeDB.fallback_font, point, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

	func _draw() -> void:
		draw_rect(Rect2(0, 0, 1600, 1100), Color("eee9db"))
		_text(Vector2(64, 57), title, 34)
		var detail = "%d distant island groupings" % arches.size() if overview else "%d islands in %d clusters" % [selected.islands.size(), selected.groups.size()]
		if not focus_group.is_empty():
			for group in selected.groups:
				if group.id == focus_group:
					detail = "%d islands in the selected cluster" % group.islands.size()
		_text(Vector2(64, 96), "Seed %d   |   %d x %d cells   |   %s" % [seed_number, area.size.x, area.size.y, detail], 20)
		draw_texture_rect(land, graph, false)
		draw_rect(graph, Color("84978a"), false, 2.0)
		if overview:
			for index in range(arches.size()):
				var arch: Dictionary = arches[index]
				var point = _point(arch.center)
				if not graph.grow(-32).has_point(point):
					continue
				_text(point + Vector2(12, -12), "A%d" % (index + 1), 19, Color("e9eed9"))
			var bounds = Rect2(_point(selected.bounds.position), Vector2(selected.bounds.size) / Vector2(area.size) * graph.size)
			draw_rect(bounds, Color("f1d18b"), false, 2.0)
			_text(bounds.end + Vector2(12, -4), "Starting archipelago", 19, Color("fff0c4"))
		else:
			var labels: Array[Rect2] = []
			for index in range(selected.islands.size()):
				var recipe: Dictionary = selected.islands[index]
				if not recipe.habitable:
					continue
				var point = _point(recipe.center)
				if not graph.has_point(point):
					continue
				draw_circle(point, 4.0, Color("efd290"))
				if index == 0:
					_text(point + Vector2(12, -10), "Home island", 18, Color("fff0c4"))
					labels.append(Rect2(point + Vector2(12, -30), Vector2(114, 24)))
			for index in range(selected.groups.size()):
				var group: Dictionary = selected.groups[index]
				if not focus_group.is_empty() and group.id != focus_group:
					continue
				var bounds = Rect2i()
				for recipe in selected.islands:
					if recipe.get("group", "") == group.id:
						bounds = recipe.bounds if not bounds.has_area() else bounds.merge(recipe.bounds)
				if not area.intersects(bounds):
					continue
				var point = _point(bounds.position) + Vector2(0, -16)
				point.x = clampf(point.x, graph.position.x + 12, graph.end.x - 220)
				point.y = clampf(point.y, graph.position.y + 28, graph.end.y - 12)
				for offset in [Vector2.ZERO, Vector2(0, -30), Vector2(0, 30), Vector2(0, -60), Vector2(0, 60), Vector2(220, 0), Vector2(-220, 0)]:
					var candidate = (point + offset).clamp(graph.position + Vector2(12, 28), graph.end - Vector2(220, 12))
					var box = Rect2(candidate - Vector2(0, 20), Vector2(210, 25))
					var blocked = false
					for other in labels:
						blocked = blocked or box.grow(4).intersects(other)
					if not blocked:
						point = candidate
						labels.append(box)
						break
				_text(point, "Cluster %d / %d islands" % [index + 1, group.islands.size()], 18, Color("fff0c4"))
		var arrow = graph.position + Vector2(graph.size.x - 40, 65)
		draw_line(arrow, arrow + Vector2(0, -26), Color("e8edda"), 2.0)
		draw_line(arrow + Vector2(0, -26), arrow + Vector2(-5, -18), Color("e8edda"), 2.0)
		draw_line(arrow + Vector2(0, -26), arrow + Vector2(5, -18), Color("e8edda"), 2.0)
		_text(arrow + Vector2(-6, -35), "N", 17, Color("e8edda"))
		var bar = Vector2(64, 978)
		var width = scale_cells / float(area.size.x) * graph.size.x
		draw_line(bar, bar + Vector2(width, 0), Color("273c39"), 3.0)
		for x in [0.0, width]:
			draw_line(bar + Vector2(x, -5), bar + Vector2(x, 5), Color("273c39"), 2.0)
		_text(bar + Vector2(0, 30), "%d cells" % scale_cells, 18)
		_text(Vector2(400, 976), "Green: land   |   Gold: " + ("starting archipelago" if overview else "islands suitable for a player home"), 20)
		_text(Vector2(400, 1010), "Geographic chart. Tiny islets below chart resolution appear as dots.", 18)
		_text(Vector2(64, 1063), "OCEAN ATLAS   /   Authored terrain, vegetation and ruins are shown in the island preview.", 17)

class SilhouetteCanvas:
	extends Node2D
	var samples: Array = []
	var water: Color
	var title = "Smaller islands, distinct coastlines"
	var description = "Six seeds   |   Complete generated land masks   |   Beaches and inland pools"
	var footnote = "Each island is fitted separately for shape comparison. The ocean charts use a shared geographic scale."

	func _text(point: Vector2, value: String, size: int = 20) -> void:
		draw_string(ThemeDB.fallback_font, point, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color("273c39"))

	func _draw() -> void:
		draw_rect(Rect2(0, 0, 1600, 1100), Color("eee9db"))
		_text(Vector2(64, 57), title, 34)
		_text(Vector2(64, 96), description, 20)
		for index in range(samples.size()):
			var sample: Dictionary = samples[index]
			var origin = Vector2(64 + (index % 3) * 500, 142 + (index / 3) * 440)
			var plot = Rect2(origin, Vector2(472, 352))
			var texture: Texture2D = sample.texture
			var fit = minf(plot.size.x / texture.get_width(), plot.size.y / texture.get_height())
			var size = Vector2(texture.get_size()) * fit
			draw_rect(plot, water)
			draw_texture_rect(texture, Rect2(plot.get_center() - size * 0.5, size), false)
			draw_rect(plot, Color("84978a"), false, 2.0)
			var detail = "%d islands / %d clusters" % [sample.islands, sample.groups] if sample.has("islands") else "%d land cells" % sample.cells
			_text(origin + Vector2(0, 383), "Seed %d / %s" % [sample.seed, detail], 20)
			_text(origin + Vector2(0, 412), "%d x %d cells" % [sample.size.x, sample.size.y], 18)
		_text(Vector2(64, 1063), footnote, 18)

func materialize_view(world: WorldData, area: Rect2i):
	var first = ProceduralTerrain.region_at(area.position)
	var last = ProceduralTerrain.region_at(area.end - Vector2i.ONE)
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var coords = Vector2i(x, y)
			if not world.is_area_loaded(ProceduralTerrain.region_rect(coords)):
				RegionFixture.install(world, OceanTerrain.generate_region(coords, world.world_seed, profile, world.content))
