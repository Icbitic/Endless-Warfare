extends SceneTree

# Native pixel regression: all corner shapes, clipped chunk seams, structures,
# map bounds, edits, and fractional zoom/pan against a single-image reference.
const SHORE_ORIGINS = [Vector2i(64, 24), Vector2i(72, 8), Vector2i(64, 8), Vector2i(64, 16), Vector2i(72, 0), Vector2i(56, 24), Vector2i(40, 32), Vector2i(56, 16), Vector2i(64, 0), Vector2i(32, 32), Vector2i(72, 24), Vector2i(72, 16), Vector2i(64, 32), Vector2i(56, 32), Vector2i(72, 32)]
const SAMPLES = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
var failures = 0
var rounded_texels = 0
var directory: String
var viewport: SubViewport
var renderer: WorldRenderer
var reference_world: WorldData
var partial_fence_pixels = PackedByteArray()
var alpha_rounding = 0
var reference_layers: Array[PackedByteArray] = []

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("TERRAIN_RENDER: " + message)

func _settle():
	var deadline = Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "terrain streaming settles")

func _viewport() -> SubViewport:
	var view = SubViewport.new()
	view.size = Vector2i(1040, 1040)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	return view

func _run():
	if DisplayServer.get_name() == "headless":
		push_error("Terrain pixel checks require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://terrain-render-test"
	check(DirAccess.make_dir_recursive_absolute(directory) == OK, "capture directory created")
	viewport = _viewport()
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.volumetric_foliage = false
	renderer.foliage_lighting = false
	renderer.environmental_animation = false
	renderer.water_effects = false # Compare the preserved authored atlas.
	renderer.mud_detail_enabled = false # Compare the unchanged authored atlas.
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	renderer.position = Vector2(16, 16)
	var world = WorldData.new(96, 1)
	world.notifications_enabled = false
	for mask in range(16):
		var anchor = Vector2i(7 + (mask % 4) * 24, 7 + (mask / 4) * 24)
		for bit in range(4):
			if mask & (1 << bit):
				var point = anchor + SAMPLES[bit]
				world.set_cell(point.x, point.y, 0, WorldTypes.Tile.LAND)
	# Opaque floors straddle both orientations of the chunk boundary.
	for point in [Vector2i(31, 49), Vector2i(32, 49), Vector2i(49, 31), Vector2i(49, 32)]:
		world.set_cell(point.x, point.y, 0, WorldTypes.Tile.LAND)
		world.set_cell(point.x, point.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	world.notifications_enabled = true
	renderer.bind_world(world)
	await _settle()
	var atlas = renderer._visuals.texture.get_image()
	var picture = viewport.get_texture().get_image()
	check(picture.save_png(directory.path_join("corner-fixture.png")) == OK, "fixture saved")
	for mask in range(15):
		var point = Vector2i(7 + (mask % 4) * 24, 7 + (mask / 4) * 24) * 8 + Vector2i(20, 20)
		var rendered = picture.get_region(Rect2i(point, Vector2i(8, 8)))
		var expected = atlas.get_region(Rect2i(SHORE_ORIGINS[mask], Vector2i(8, 8)))
		check(_mismatches(rendered, expected) == 0, "authored pixels for corner shape %d, including shapes crossing chunk seams" % mask)
	_check_mud_atlas(atlas)
	_check_path_atlas(atlas)
	_check_farm_atlas(atlas)
	world = _mud_fixture()
	renderer.bind_world(world)
	await _settle()
	check(viewport.get_texture().get_image().save_png(directory.path_join("mud-corner-fixture.png")) == OK, "all 81 grass/mud/water combinations captured")
	var reference_view = _viewport()
	var reference = Sprite2D.new()
	reference.centered = false
	reference.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	reference.texture = ImageTexture.create_from_image(_reference(world, atlas))
	reference_view.add_child(reference)
	for zoom in [1.0, 2.0, 4.0, 1.3, 2.4, 3.7]:
		var road_pan = Vector2(520.3, 520.7) - Vector2(37 * 8, 115 * 8) * zoom
		var bridge_pan = Vector2(520.3, 520.7) - Vector2(95 * 8, 115 * 8) * zoom
		var farm_pan = Vector2(520.3, 520.7) - Vector2(36 * 8, 124 * 8) * zoom
		for pan in [Vector2(16, 16), Vector2(16.3, 16.7), road_pan, bridge_pan, farm_pan]:
			renderer.scale = Vector2.ONE * zoom
			renderer.position = pan
			reference.scale = renderer.scale
			reference.position = pan
			await _settle()
			var actual = viewport.get_texture().get_image()
			var expected = reference_view.get_texture().get_image()
			var mismatches = _mismatches(actual, expected, zoom, pan, true)
			if mismatches > 0:
				actual.save_png(directory.path_join("mismatch-actual-%s-%s.png" % [zoom, pan.x]))
				expected.save_png(directory.path_join("mismatch-expected-%s-%s.png" % [zoom, pan.x]))
			print("TERRAIN_PIXELS: zoom=", zoom, " pan=", pan, " mismatches=", mismatches, " texel_boundary_rounding=", rounded_texels, " fence_alpha_rounding=", alpha_rounding)
			check(mismatches == 0, "terrain, roads, farms, fences and bridge supports agree across chunks at zoom %s and pan %s" % [zoom, pan])
			if pan != Vector2(16, 16):
				actual.save_png(directory.path_join("zoom-%s.png" % zoom))
	# Editing a seam corner invalidates all meshes sharing that display tile.
	world.set_cell(32, 31, 0, WorldTypes.Tile.MUD)
	world.set_cell(32, 124, WorldTypes.Layer.PLANT, WorldTypes.Tile.YOUNG_CROPS)
	world.set_cell(31, 127, WorldTypes.Layer.FENCE, -1)
	reference.texture = ImageTexture.create_from_image(_reference(world, atlas))
	await _settle()
	check(_mismatches(viewport.get_texture().get_image(), reference_view.get_texture().get_image(), renderer.scale.x, renderer.position, true) == 0, "edited shared terrain, crop and fence corners rebuild without stale halves")
	print("TERRAIN_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); ", ProjectSettings.globalize_path(directory))
	quit(0 if failures == 0 else 1)

func _mud_fixture() -> WorldData:
	var world = WorldData.new(128, 1)
	world.notifications_enabled = false
	var index = 0
	for land in range(16):
		for mud in range(16):
			if (mud & land) != mud:
				continue
			var anchor = Vector2i(4 + (index % 9) * 12, 4 + (index / 9) * 12)
			for bit in range(4):
				if land & (1 << bit):
					var point = anchor + SAMPLES[bit]
					world.set_cell(point.x, point.y, 0, WorldTypes.Tile.MUD if mud & (1 << bit) else WorldTypes.Tile.LAND)
			index += 1
	check(index == 81, "all three-material corner combinations included")
	for point in [Vector2i(31, 49), Vector2i(32, 49), Vector2i(49, 31), Vector2i(49, 32)]:
		world.set_cell(point.x, point.y, 0, WorldTypes.Tile.MUD)
		world.set_cell(point.x, point.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	# Roads straddle a chunk edge and the mud/grass boundary. Their background
	# must show the underlying material at integer and fractional zoom levels.
	for y in range(109, 121):
		for x in range(23, 55):
			world.set_cell(x, y, 0, WorldTypes.Tile.MUD if x < 40 else WorldTypes.Tile.LAND)
	for x in range(24, 51):
		world.set_cell(x, 112, 1, WorldTypes.Tile.DIRT_ROAD if x < 40 else WorldTypes.Tile.STONE_ROAD)
	for x in range(24, 37):
		world.set_cell(x, 116, 1, WorldTypes.Tile.STONE_ROAD)
	for y in range(116, 119):
		world.set_cell(36, y, 1, WorldTypes.Tile.STONE_ROAD)
	for x in range(36, 51):
		world.set_cell(x, 118, 1, WorldTypes.Tile.STONE_ROAD)
	# Original bridge sprites in both orientations, with deck and support halves
	# crossing chunk boundaries. Approaches mix dirt and stone at the abutments.
	for y in range(109, 124):
		for x in range(55, 77):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER if x in range(62, 68) else WorldTypes.Tile.LAND)
	for x in range(61, 69):
		world.set_cell(x, 112, 1, WorldTypes.Tile.BRIDGE)
	world.set_cell(60, 112, 1, WorldTypes.Tile.DIRT_ROAD)
	world.set_cell(69, 112, 1, WorldTypes.Tile.STONE_ROAD)
	for y in range(109, 124):
		for x in range(91, 100):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER if y in range(114, 117) else WorldTypes.Tile.LAND)
	for y in range(113, 118):
		world.set_cell(95, y, 1, WorldTypes.Tile.BRIDGE)
	for y in range(28, 36):
		for x in range(115, 127):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER if x in range(119, 123) else WorldTypes.Tile.LAND)
	for x in range(118, 124):
		world.set_cell(x, 31, 1, WorldTypes.Tile.BRIDGE)
	# All farm row stages and weathered/open fences cross the horizontal chunk
	# seam. A crop gap must retain the complete soil row's authored end caps.
	for y in range(120, 128):
		for x in range(22, 55):
			world.set_cell(x, y, 0, WorldTypes.Tile.MUD if x < 40 else WorldTypes.Tile.LAND)
			if (x in [22, 52] or y in [120, 127]) and x <= 52 and Vector2i(x, y) not in [Vector2i(52, 123), Vector2i(28, 120)]:
				world.set_cell(x, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for crop_index in range(3):
		var y = [121, 124, 126][crop_index]
		for x in range(25, 50):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
			if crop_index < 2 and x != 36:
				world.set_cell(x, y, WorldTypes.Layer.PLANT, WorldTypes.Tile.YOUNG_CROPS if crop_index == 0 else WorldTypes.Tile.RIPE_CROPS)
	world.set_cell(54, 125, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
	world.set_cell(54, 125, WorldTypes.Layer.PLANT, WorldTypes.Tile.YOUNG_CROPS)
	world.notifications_enabled = true
	return world

func _check_mud_atlas(atlas: Image) -> void:
	# Independent expectations from the unchanged authored source, rather than
	# comparing the compiled atlas with itself. Shore colors must survive every
	# valid mud subset; authored mud edges are copied exactly on dry ground.
	var original: Image = load("res://asset/Tiles.png").get_image()
	var paths: TileSet = load("res://tilesets/path.tres")
	var mud_source: TileSetAtlasSource = paths.get_source(3)
	var variants: Dictionary = mud_source.get_meta("variants")
	var visuals: TileVisuals = renderer._visuals
	for mud in range(1, 16):
		var mask = 0
		for bit in range(4):
			if mud & (1 << bit):
				mask |= 1 << TileVisuals.TERRAIN_CORNERS[bit]
		for x in range(16):
			var region = visuals.terrain_region(15, Vector2i(x, 0), mud)
			var image = atlas.get_region(Rect2i(region))
			var authored = false
			for coordinate in variants.get(mask, []):
				var expected = original.get_region(mud_source.get_tile_texture_region(coordinate))
				authored = authored or _mismatches(image, expected) == 0
			if mud not in [6, 9]:
				check(authored, "mud corner %d retains the original artwork" % mud)
			else:
				for bit in range(4):
					var offset = Vector2i((bit % 2) * 4, (bit / 2) * 4)
					if not mud & (1 << bit):
						check(_mismatches(image.get_region(Rect2i(offset, Vector2i(4, 4))), original.get_region(Rect2i(0, 0, 4, 4))) == 0, "missing diagonal artwork leaves dry grass quarters intact")
					else:
						var matches_corner = false
						for coordinate in variants[1 << TileVisuals.TERRAIN_CORNERS[bit]]:
							var source = mud_source.get_tile_texture_region(coordinate)
							matches_corner = matches_corner or _mismatches(image.get_region(Rect2i(offset, Vector2i(4, 4))), original.get_region(Rect2i(source.position + offset, Vector2i(4, 4)))) == 0
						check(matches_corner, "diagonal mud quarters retain authored single-corner pixels")
	var grass_color = original.get_pixel(0, 0)
	for land in range(1, 15):
		var shore = original.get_region(Rect2i(SHORE_ORIGINS[land], Vector2i(8, 8)))
		for mud in range(1, 16):
			if (mud & land) != mud:
				continue
			var mixed = atlas.get_region(Rect2i(visuals.terrain_region(land, Vector2i.ZERO, mud)))
			var preserved = true
			for y in range(8):
				for x in range(8):
					if shore.get_pixel(x, y) != grass_color:
						preserved = preserved and shore.get_pixel(x, y) == mixed.get_pixel(x, y)
			check(preserved, "mud never paints over water or authored bank pixels")

func _check_path_atlas(atlas: Image) -> void:
	var original: Image = load("res://asset/Tiles.png").get_image()
	var grass_color = original.get_pixel(0, 0)
	var paths: TileSet = load("res://tilesets/path.tres")
	for tile in range(WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.DIRT_ROAD + 1):
		var source: TileSetAtlasSource = paths.get_source(TileCatalog.source_for(tile))
		var regions = {source.get_tile_texture_region(source.get_meta("icon")): true}
		for choices in source.get_meta("variants").values():
			for coordinate in choices:
				regions[source.get_tile_texture_region(coordinate)] = true
		var expected: Array[Image] = []
		for region in regions:
			var image = original.get_region(region)
			for y in range(8):
				for x in range(8):
					if image.get_pixel(x, y) == grass_color:
						image.set_pixel(x, y, Color.TRANSPARENT)
			expected.append(image)
		var checked = {}
		for mask in range(512):
			for x in range(16):
				var region = Rect2i(renderer._visuals.tile_region(tile, 1, mask, Vector2i(x, 0)))
				if checked.has(region):
					continue
				checked[region] = true
				var image = atlas.get_region(region)
				var authored = false
				for choice in expected:
					authored = authored or _mismatches(image, choice) == 0
				check(authored, "path overlay removes only the flat grass backing and preserves road pixels")

func _check_farm_atlas(atlas: Image) -> void:
	var original: Image = load("res://asset/Tiles.png").get_image()
	var grass = original.get_pixel(0, 0)
	var tiles = [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]
	for stage in range(3):
		for section in range(4):
			var expected = original.get_region(Rect2i(80 + section * 8, stage * 8, 8, 8))
			for y in range(8):
				for x in range(8):
					if expected.get_pixel(x, y) == grass:
						expected.set_pixel(x, y, Color.TRANSPARENT)
			var mask = [32, 40, 8, 0][section]
			var source = renderer._visuals.tile_region(tiles[stage], TileCatalog.layer_for(tiles[stage]), mask, Vector2i.ZERO)
			check(_mismatches(atlas.get_region(Rect2i(source)), expected) == 0, "farm stage %d section %d preserves original soil and crop pixels" % [stage, section])

func _reference(world: WorldData, atlas: Image) -> Image:
	# CPU blit the complete display grid, with no chunk partition or UV meshes.
	var image = Image.create(world.map_size * 8, world.map_size * 8, false, Image.FORMAT_RGBA8)
	var bounds = Rect2i(Vector2i.ZERO, image.get_size())
	var overlays: Array[Image] = []
	for _layer in range(4):
		var overlay = Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
		overlay.fill(Color.TRANSPARENT)
		overlays.append(overlay)
	for y in range(-1, world.map_size):
		for x in range(-1, world.map_size):
			var mask = 0
			var mud = 0
			for bit in range(4):
				var point = Vector2i(x, y) + SAMPLES[bit]
				var tile = world.get_cell(point.x, point.y, 0)
				if tile in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]:
					mask |= 1 << bit
				if tile == WorldTypes.Tile.MUD:
					mud |= 1 << bit
			var rect = Rect2i(Vector2i(x, y) * 8 + Vector2i(4, 4), Vector2i(8, 8))
			var clipped = rect.intersection(bounds)
			if not clipped.has_area():
				continue
			var source = Vector2i(renderer._visuals.terrain_region(mask, Vector2i(x, y), mud).position) + clipped.position - rect.position
			image.blit_rect(atlas, Rect2i(source, clipped.size), clipped.position)
	reference_layers.clear()
	reference_layers.append(image.get_data())
	for point in [Vector2i(31, 49), Vector2i(32, 49), Vector2i(49, 31), Vector2i(49, 32)]:
		image.blit_rect(atlas, Rect2i(40, 8, 8, 8), point * 8)
		overlays[1].blit_rect(atlas, Rect2i(40, 8, 8, 8), point * 8)
	reference_world = world
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			if local.z != WorldTypes.Layer.PATH:
				continue
			var point = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			var tile = world.chunks[coords].objects[local]
			var mask = 0
			var bit = 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var other = world.get_cell(point.x + dx, point.y + dy, 1)
					var connected = other == tile or (tile in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD] and other in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD, WorldTypes.Tile.BRIDGE])
					if connected:
						mask |= 1 << bit
					bit += 1
			var region = renderer._visuals.tile_region(tile, 1, mask, point)
			if tile == WorldTypes.Tile.BRIDGE:
				# Expectations name the original atlas sections independently of the
				# renderer's bridge lookup, including caps and extended supports.
				if mask & (8 | 32):
					region = Rect2(136 if mask & 8 and mask & 32 else (128 if mask & 32 else 144), 32, 8, 16)
				else:
					region = Rect2(152, 40 if mask & 2 and mask & 128 else (32 if mask & 128 else 48), 8, 8)
			image.blend_rect(atlas, Rect2i(region), point * 8)
			overlays[0].blit_rect(atlas, Rect2i(region), point * 8)
	# Fields stay separate from the path layer. Reference their actual authored
	# rows and fence atlas, then place crops above soil in deterministic order.
	var fence_source: TileSetAtlasSource = load("res://tilesets/fence.tres").get_source(0)
	var fence_variants: Dictionary = fence_source.get_meta("variants")
	partial_fence_pixels.resize(image.get_width() * image.get_height())
	partial_fence_pixels.fill(0)
	for layer in [WorldTypes.Layer.FLOOR, WorldTypes.Layer.FENCE, WorldTypes.Layer.PLANT]:
		for y in range(world.map_size):
			for x in range(world.map_size):
				var tile = world.get_cell(x, y, layer)
				if tile in [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
					var mask = int(world.get_cell(x - 1, y, WorldTypes.Layer.FLOOR) == WorldTypes.Tile.TILLED_SOIL) * 8
					mask |= int(world.get_cell(x + 1, y, WorldTypes.Layer.FLOOR) == WorldTypes.Tile.TILLED_SOIL) * 32
					var source = Rect2i(renderer._visuals.tile_region(tile, layer, mask, Vector2i(x, y)))
					image.blend_rect(atlas, source, Vector2i(x, y) * 8)
					overlays[1 if layer == WorldTypes.Layer.FLOOR else 3].blit_rect(atlas, source, Vector2i(x, y) * 8)
				elif tile == WorldTypes.Tile.FENCE:
					var mask = 16
					for entry in [[Vector2i.UP, 2], [Vector2i.LEFT, 8], [Vector2i.RIGHT, 32], [Vector2i.DOWN, 128]]:
						if world.get_cell(x + entry[0].x, y + entry[0].y, layer) == tile:
							mask |= entry[1]
					var coordinates: Vector2i = fence_variants[mask][0]
					var region = fence_source.get_tile_texture_region(coordinates)
					image.blend_rect(atlas, region, Vector2i(x, y) * 8)
					overlays[2].blit_rect(atlas, region, Vector2i(x, y) * 8)
					for sy in range(8):
						for sx in range(8):
							var alpha = atlas.get_pixelv(region.position + Vector2i(sx, sy)).a
							if alpha > 0.0 and alpha < 1.0:
								partial_fence_pixels[(y * 8 + sy) * image.get_width() + x * 8 + sx] = 1
	for overlay in overlays:
		reference_layers.append(overlay.get_data())
	return image

func _mismatches(first: Image, second: Image, zoom: float = 1.0, pan: Vector2 = Vector2.ZERO, allow_boundary: bool = false) -> int:
	rounded_texels = 0
	alpha_rounding = 0
	if first.get_size() != second.get_size():
		return first.get_width() * first.get_height()
	first.convert(Image.FORMAT_RGBA8)
	second.convert(Image.FORMAT_RGBA8)
	var a = first.get_data()
	var b = second.get_data()
	var count = 0
	for pixel in range(first.get_width() * first.get_height()):
		var offset = pixel * 4
		if a[offset] != b[offset] or a[offset + 1] != b[offset + 1] or a[offset + 2] != b[offset + 2] or a[offset + 3] != b[offset + 3]:
			if allow_boundary and _fence_alpha_rounding(a, b, pixel, first.get_size(), zoom, pan):
				alpha_rounding += 1
				continue
			# Mesh and Sprite2D interpolation may round an exact texel boundary
			# differently. Only accept the adjacent expected pixel at that boundary;
			# atlas bleed in otherwise uniform water still fails this comparison.
			if allow_boundary and _texel_boundary(a, b, pixel, first.get_size(), zoom, pan):
				rounded_texels += 1
				continue
			if allow_boundary and count < 12:
				var screen = Vector2(pixel % first.get_width() + 0.5, pixel / first.get_width() + 0.5)
				print("PIXEL_DIFFERENCE: screen=", screen, " world=", (screen - pan) / zoom, " actual=", first.get_pixelv(Vector2i(screen)), " expected=", second.get_pixelv(Vector2i(screen)))
			count += 1
	return count

func _fence_alpha_rounding(actual: PackedByteArray, expected: PackedByteArray, pixel: int, size: Vector2i, zoom: float, pan: Vector2) -> bool:
	# The authored fence shadow has alpha 215. GPU/CPU fixed-point blending can
	# differ by one byte; only confirmed translucent fence texels get tolerance.
	if reference_world == null:
		return false
	var sample = Vector2i(((Vector2(pixel % size.x + 0.5, pixel / size.x + 0.5) - pan) / zoom).floor())
	var width = reference_world.map_size * WorldTypes.CELL_SIZE
	if sample.x < 0 or sample.y < 0 or sample.x >= width or sample.y >= width or partial_fence_pixels[sample.y * width + sample.x] == 0:
		return false
	for channel in range(4):
		if absi(actual[pixel * 4 + channel] - expected[pixel * 4 + channel]) > 1:
			return false
	return true

func _texel_boundary(actual: PackedByteArray, _expected: PackedByteArray, pixel: int, size: Vector2i, zoom: float, pan: Vector2) -> bool:
	var sample = (Vector2(pixel % size.x + 0.5, pixel / size.x + 0.5) - pan) / zoom
	var horizontal = absf(sample.x - roundf(sample.x)) < 0.001
	var vertical = absf(sample.y - roundf(sample.y)) < 0.001
	if not horizontal and not vertical or reference_world == null:
		return false
	var width = reference_world.map_size * WorldTypes.CELL_SIZE
	var offsets = PackedInt32Array()
	for dy in range(-int(vertical), 1):
		for dx in range(-int(horizontal), 1):
			var point = Vector2i(roundi(sample.x) if horizontal else floori(sample.x), roundi(sample.y) if vertical else floori(sample.y)) + Vector2i(dx, dy)
			if point.x >= 0 and point.y >= 0 and point.x < width and point.y < width:
				offsets.append((point.y * width + point.x) * 4)
	# Each separate mesh layer can round this exact shared boundary to either
	# adjacent authored texel. Compose only those independently known texels;
	# a flattened image cannot express a road selecting transparency while its
	# terrain chooses the opposite side. No interior pixel receives tolerance.
	var colors: Dictionary[int, bool] = {}
	for offset in offsets:
		colors[_rgb(reference_layers[0], offset)] = false
	for layer in range(1, reference_layers.size()):
		var foregrounds: Dictionary[int, bool] = {}
		var values = reference_layers[layer]
		for offset in offsets:
			foregrounds[_rgb(values, offset) | (int(values[offset + 3]) << 24)] = true
		var next: Dictionary[int, bool] = {}
		for foreground in foregrounds:
			var alpha = (foreground >> 24) & 255
			for background in colors:
				if alpha == 0:
					next[background] = colors[background]
				elif alpha == 255:
					next[foreground & 0xffffff] = false
				else:
					var mixed = 0
					for shift in [0, 8, 16]:
						var value = (((background >> shift) & 255) * (255 - alpha) + ((foreground >> shift) & 255) * alpha) / 255
						mixed |= int(value) << shift
					next[mixed] = true
		colors = next
	var actual_rgb = _rgb(actual, pixel * 4)
	if actual[pixel * 4 + 3] != 255:
		return false
	if colors.has(actual_rgb):
		return true
	for color in colors:
		if colors[color] and [0, 8, 16].all(func(shift): return absi(((actual_rgb >> shift) & 255) - ((color >> shift) & 255)) <= 1):
			return true
	return false

func _rgb(bytes: PackedByteArray, offset: int) -> int:
	return int(bytes[offset]) | (int(bytes[offset + 1]) << 8) | (int(bytes[offset + 2]) << 16)
