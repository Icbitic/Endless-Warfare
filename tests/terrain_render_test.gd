extends SceneTree
const RenderFixture = preload("res://tests/support/render_fixture.gd")
const FloorReference = preload("res://tests/support/floor_reference.gd")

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
	renderer.procedural_grass = false
	renderer.cloud_shadows = false
	renderer.foliage_lighting = false
	renderer.environmental_animation = false
	renderer.water_effects = false # Compare the preserved authored atlas.
	renderer.mud_detail_enabled = false # Compare the unchanged authored atlas.
	renderer.island_ground_enabled = false # The independent landscape treatment is outside this atlas oracle.
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	var restore_display = RenderFixture.native_atlas(renderer)
	renderer._visuals.mesh_objects.details_enabled = false # No cosmetic objects in the canonical atlas oracle.
	renderer.set_presentation_parameter("meadow_enabled", false)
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
	RenderFixture.isolate_authored_objects(renderer)
	await _settle()
	var atlas = renderer._visuals.texture.get_image()
	var picture = viewport.get_texture().get_image()
	check(picture.save_png(directory.path_join("corner-fixture.png")) == OK, "fixture saved")
	# Each authored texel covers one screen pixel; four camera positions keep
	# every corner inside the viewport, including the southeast seam.
	renderer.scale = Vector2.ONE * WorldTypes.PIXELS_PER_UNIT
	for quadrant in range(4):
		var start = Vector2i(quadrant % 2, quadrant / 2) * 2
		renderer.position = Vector2(16, 16) - Vector2(start) * 24.0 * WorldTypes.CELL_PIXELS
		await _settle()
		picture = viewport.get_texture().get_image()
		for y in range(start.y, start.y + 2):
			for x in range(start.x, start.x + 2):
				var mask = y * 4 + x
				var anchor = Vector2i(7 + x * 24, 7 + y * 24)
				var point = anchor * WorldTypes.CELL_PIXELS + Vector2i.ONE * 8 + Vector2i(renderer.position)
				var region = Rect2i(renderer._visuals.terrain_region(mask, anchor))
				var rendered = picture.get_region(Rect2i(point, region.size))
				var expected = atlas.get_region(region)
				check(_mismatches(rendered, expected) == 0, "native bank pixels for corner shape %d" % mask)
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	_check_mud_atlas(atlas)
	_check_path_atlas(atlas)
	_check_farm_atlas(atlas)
	world = _mud_fixture()
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	await _settle()
	check(viewport.get_texture().get_image().save_png(directory.path_join("mud-corner-fixture.png")) == OK, "all 81 grass/mud/water combinations captured")
	var reference_view = _viewport()
	var ocean = ColorRect.new()
	ocean.color = renderer._visuals.water_color
	ocean.size = Vector2(reference_view.size)
	reference_view.add_child(ocean)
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
			reference.scale = renderer.scale / WorldTypes.PIXELS_PER_UNIT
			reference.position = pan
			await _settle()
			var actual = viewport.get_texture().get_image()
			var expected = reference_view.get_texture().get_image()
			var mismatches = _mismatches(actual, expected, zoom, pan, true)
			if mismatches > 0:
				actual.save_png(directory.path_join("mismatch-actual-%s-%s.png" % [zoom, pan.x]))
				expected.save_png(directory.path_join("mismatch-expected-%s-%s.png" % [zoom, pan.x]))
			print("TERRAIN_PIXELS: zoom=", zoom, " pan=", pan, " mismatches=", mismatches, " texel_boundary_rounding=", rounded_texels)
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
	# Adding a right neighbour extends both rails of an end post in the
	# adjacent chunk. Native sprites have no overhang to hide stale connections.
	var seam_cell = Rect2i(31 * 16, 32 * 16, 16, 16)
	var old_cell = reference.texture.get_image().get_region(seam_cell).get_data()
	var old_version: int = renderer._versions.get(Vector2i(0, 1), 0)
	world.set_cell(32, 32, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	check(renderer._versions.get(Vector2i(0, 1), 0) > old_version, "connected fence edits invalidate the neighbouring post's chunk")
	renderer.scale = Vector2.ONE * WorldTypes.PIXELS_PER_UNIT
	renderer.position = Vector2(viewport.size) * 0.5 - Vector2(32, 32) * WorldTypes.CELL_PIXELS
	reference.scale = renderer.scale / WorldTypes.PIXELS_PER_UNIT
	reference.position = renderer.position
	var edited_reference = _reference(world, atlas)
	check(edited_reference.get_region(seam_cell).get_data() != old_cell, "the connection edit actually changes pixels in the neighbouring chunk")
	reference.texture = ImageTexture.create_from_image(edited_reference)
	await _settle()
	check(_mismatches(viewport.get_texture().get_image(), reference_view.get_texture().get_image()) == 0, "fence connectivity edits leave no stale cap at either chunk seam")
	# Now compare the shipped compositor at the same fractional poses. Its
	# coverage filter intentionally differs from the raw Sprite2D oracle.
	reference_view.queue_free()
	restore_display.call()
	var combined = await _screen_images()
	renderer._visuals._uniform_terrain = PackedInt32Array()
	renderer.bind_world(world)
	var separate = await _screen_images()
	check(combined == separate,"combined and per-tile meshes display identical filtered frames")
	print("TERRAIN_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); ", ProjectSettings.globalize_path(directory))
	quit(0 if failures == 0 else 1)

func _screen_images() -> Array:
	var images = []
	for zoom in [1.0,2.0,4.0,1.3,2.4,3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(520.3,520.7) - Vector2(37*8,115*8)*zoom
		await _settle()
		images.append(viewport.get_texture().get_image().get_data())
	return images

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
	world.set_cell(30, 32, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.set_cell(31, 32, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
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
					var offset = Vector2i((bit % 2) * 8, (bit / 2) * 8)
					if not mud & (1 << bit):
						check(_mismatches(image.get_region(Rect2i(offset, Vector2i(8, 8))), original.get_region(Rect2i(0, 256, 8, 8))) == 0, "missing diagonal artwork leaves dry grass quarters intact")
					else:
						var matches_corner = false
						for coordinate in variants[1 << TileVisuals.TERRAIN_CORNERS[bit]]:
							var source = mud_source.get_tile_texture_region(coordinate)
							matches_corner = matches_corner or _mismatches(image.get_region(Rect2i(offset, Vector2i(8, 8))), original.get_region(Rect2i(source.position + offset, Vector2i(8, 8)))) == 0
						check(matches_corner, "diagonal mud quarters retain authored single-corner pixels")
	var grass_color = original.get_pixelv(TerrainBlendAtlas.GRASS_KEY)
	for land in range(1, 15):
		var shore = original.get_region(Rect2i(Vector2i(0, 256) + SHORE_ORIGINS[land] * 2, Vector2i(16, 16)))
		for mud in range(1, 16):
			if (mud & land) != mud:
				continue
			var mixed = atlas.get_region(Rect2i(visuals.terrain_region(land, Vector2i.ZERO, mud)))
			var preserved = true
			for y in range(16):
				for x in range(16):
					if shore.get_pixel(x, y) != grass_color:
						preserved = preserved and shore.get_pixel(x, y) == mixed.get_pixel(x, y)
			check(preserved, "mud never paints over water or authored bank pixels")

func _check_path_atlas(atlas: Image) -> void:
	var original: Image = load("res://asset/Tiles.png").get_image()
	var paths: TileSet = load("res://tilesets/path.tres")
	for tile in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD, WorldTypes.Tile.CEMENT_ROAD]:
		var source: TileSetAtlasSource = paths.get_source(ContentCatalog.built_in().source_for(tile))
		var regions = {source.get_tile_texture_region(source.get_meta("icon")): true}
		for choices in source.get_meta("variants").values():
			for coordinate in choices:
				regions[source.get_tile_texture_region(coordinate)] = true
		var checked = {}
		for mask in range(512):
			for x in range(16):
				var region = Rect2i(renderer._visuals.tile_region(tile, 1, mask, Vector2i(x, 0)))
				if checked.has(region):
					continue
				checked[region] = true
				check(regions.has(region), "paths sample native tile coordinates")
				check(atlas.get_region(region).get_data() == original.get_region(region).get_data(), "paths preserve painted colours and alpha")

func _check_farm_atlas(atlas: Image) -> void:
	var original: Image = load("res://asset/Tiles.png").get_image()
	var tiles = [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]
	for stage in range(3):
		for section in range(4):
			var expected = original.get_region(Rect2i(160 + section * 16, 256 + stage * 16, 16, 16))
			var mask = [32, 40, 8, 0][section]
			var source = renderer._visuals.tile_region(tiles[stage], ContentCatalog.built_in().layer_for(tiles[stage]), mask, Vector2i.ZERO)
			check(_mismatches(atlas.get_region(Rect2i(source)), expected) == 0, "farm stage %d section %d preserves original soil and crop pixels" % [stage, section])

func _reference(world: WorldData, atlas: Image) -> Image:
	# CPU blit the complete display grid, with no chunk partition or UV meshes.
	var image = Image.create(world.map_size * 16, world.map_size * 16, false, Image.FORMAT_RGBA8)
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
			var rect = Rect2i(Vector2i(x, y) * 16 + Vector2i(8, 8), Vector2i(16, 16))
			var clipped = rect.intersection(bounds)
			if not clipped.has_area():
				continue
			var source = Vector2i(renderer._visuals.terrain_region(mask, Vector2i(x, y), mud).position) + clipped.position - rect.position
			image.blit_rect(atlas, Rect2i(source, clipped.size), clipped.position)
	reference_layers.clear()
	reference_layers.append(image.get_data())
	var floors = FloorReference.paint(world, renderer._visuals, atlas)
	image.blend_rect(floors, bounds, Vector2i.ZERO)
	overlays[1].blit_rect(floors, bounds, Vector2i.ZERO)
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
					region = Rect2(272 if mask & 8 and mask & 32 else (256 if mask & 32 else 288), 320, 16, 32)
				else:
					region = Rect2(304, 336 if mask & 2 and mask & 128 else (320 if mask & 128 else 352), 16, 16)
			image.blend_rect(atlas, Rect2i(region), point * 16)
			overlays[0].blit_rect(atlas, Rect2i(region), point * 16)
	# Fields stay separate from the path layer. Reference their actual authored
	# rows and fence atlas, then place crops above soil in deterministic order.
	var fence_source: TileSetAtlasSource = load("res://tilesets/fence.tres").get_source(0)
	var fence_variants: Dictionary = fence_source.get_meta("variants")
	var fence_periods: Dictionary = fence_source.get_meta("variant_periods", {})
	for layer in [WorldTypes.Layer.FLOOR, WorldTypes.Layer.FENCE, WorldTypes.Layer.PLANT]:
		for y in range(world.map_size):
			for x in range(world.map_size):
				var tile = world.get_cell(x, y, layer)
				if tile in [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
					var mask = int(world.get_cell(x - 1, y, WorldTypes.Layer.FLOOR) == WorldTypes.Tile.TILLED_SOIL) * 8
					mask |= int(world.get_cell(x + 1, y, WorldTypes.Layer.FLOOR) == WorldTypes.Tile.TILLED_SOIL) * 32
					var source = Rect2i(renderer._visuals.tile_region(tile, layer, mask, Vector2i(x, y)))
					var position = Vector2i(x, y) * 16
					if layer == WorldTypes.Layer.PLANT:
						# The planted drawing includes transparent side margins.
						var pose = renderer._visuals.animation_region(Rect2(source), Vector2i(x, y))
						source = Rect2i(pose.region)
						position.x -= pose.padding
					image.blend_rect(atlas, source, position)
					overlays[1 if layer == WorldTypes.Layer.FLOOR else 3].blend_rect(atlas, source, position)
				elif tile == WorldTypes.Tile.FENCE:
					var mask = 16
					for entry in [[Vector2i.UP, 2], [Vector2i.LEFT, 8], [Vector2i.RIGHT, 32], [Vector2i.DOWN, 128]]:
						if world.get_cell(x + entry[0].x, y + entry[0].y, layer) == tile:
							mask |= entry[1]
					var choices: Array = fence_variants[mask]
					var choice = renderer._visuals._variant(Vector2i(x, y), choices.size())
					if fence_periods.has(mask):
						var period: Vector2i = fence_periods[mask]
						choice = (posmod(x, period.x) + posmod(y, period.y) * period.x) % choices.size()
					var coordinates: Vector2i = choices[choice]
					var region = fence_source.get_tile_texture_region(coordinates)
					var position = Vector2i(x, y) * 16 + Vector2i(0, 16 - region.size.y)
					image.blend_rect(atlas, region, position)
					overlays[2].blend_rect(atlas, region, position)
	for overlay in overlays:
		reference_layers.append(overlay.get_data())
	return image

func _mismatches(first: Image, second: Image, zoom: float = 1.0, pan: Vector2 = Vector2.ZERO, allow_boundary: bool = false) -> int:
	rounded_texels = 0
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

func _texel_boundary(actual: PackedByteArray, _expected: PackedByteArray, pixel: int, size: Vector2i, zoom: float, pan: Vector2) -> bool:
	var sample = (Vector2(pixel % size.x + 0.5, pixel / size.x + 0.5) - pan) * WorldTypes.PIXELS_PER_UNIT / zoom
	var horizontal = absf(sample.x - roundf(sample.x)) < 0.001
	var vertical = absf(sample.y - roundf(sample.y)) < 0.001
	if not horizontal and not vertical or reference_world == null:
		return false
	var width = reference_world.map_size * WorldTypes.CELL_PIXELS
	# At the finite map perimeter, rounding may select the clear exterior rather
	# than its first/last texel. Accept only an adjacent oracle pixel whose map
	# coordinate is outside the map, never an arbitrary missing interior pixel.
	for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var neighbor = Vector2i(pixel % size.x, pixel / size.x) + step
		var point = (Vector2(neighbor) + Vector2.ONE * 0.5 - pan) * WorldTypes.PIXELS_PER_UNIT / zoom
		if not Rect2i(Vector2i.ZERO, size).has_point(neighbor) or Rect2(0, 0, width, width).has_point(point):
			continue
		if _rgb(actual, pixel * 4) == _rgb(_expected, (neighbor.y * size.x + neighbor.x) * 4) and actual[pixel * 4 + 3] == _expected[(neighbor.y * size.x + neighbor.x) * 4 + 3]:
			return true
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
