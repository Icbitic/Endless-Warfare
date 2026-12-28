extends SceneTree

const GROUND = [WorldTypes.Tile.WATER, WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND]
var failures = 0
var pool_cells = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BEACHES: " + message)

func _run() -> void:
	var beach_cells = 0
	for seed_value in [1, 42, 12345, 99]:
		beach_cells += _check_generation(seed_value)
	check(beach_cells > 2000, "production geography includes substantial beaches while permitting steep islands without sand")
	check(pool_cells > 100, "production beach checks also cover enclosed freshwater banks")
	_check_coherent_strands()
	_check_bathymetry()
	_check_profile()
	_check_materials()
	print("BEACHES_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _check_generation(seed_value: int) -> int:
	var generated = IslandFixture.create(seed_value)
	var world: WorldData = generated.world
	var reported: Dictionary = generated.report.beaches
	var profile = TerrainGenerationProfile.new()
	profile.beach_density = 0.0
	var without_beaches = IslandFixture.create(seed_value, profile)
	var original: WorldData = without_beaches.world
	check(without_beaches.report.beaches.sand_cells == 0, "beaches can be disabled")
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, profile)
	for y in range(world.map_size):
		for x in range(world.map_size):
			context.land[y * context.size + x] = int(world.get_cell(x, y, 0) != WorldTypes.Tile.WATER)
	context.find_islands()
	var ocean = context.ocean_water()
	var habitat = context.habitat()
	var sand = 0
	var pools = 0
	var same_geography = true
	var coast_only = true
	var clear_lower = true
	var plants = 0
	var supports = true
	var pool_banks = true
	var gentle_beaches = true
	var headland_buffer = true
	var raised = PackedByteArray()
	raised.resize(context.land.size())
	for cell in context.shores:
		if habitat.coast_distance[cell] == 0:
			var sample = ShoreProfile.survey(context.land, generated.heights, PackedByteArray(), context.size, cell, ShoreProfile.outward(context.land, context.size, cell), 1.0)
			raised[cell] = int(ShoreProfile.edge(sample) == ShoreProfile.Edge.STEEP)
	var clearance = TerrainKernel.new().distance_grid(Vector2i.ONE * context.size, raised, 5)
	var available_coast = 0
	var sandy_coast = 0
	var beach_pass = BeachesPass.new()
	for cell in context.shores:
		var pos = Vector2i(cell % context.size, cell / context.size)
		if habitat.coast_distance[cell] != 0 or clearance[cell] < 4.0 or context.reserved(pos, 4) or beach_pass._near_pool(pos, context, ocean):
			continue
		available_coast += 1
		sandy_coast += int(world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.SAND)
	for y in range(context.size):
		for x in range(context.size):
			var tile = world.get_cell(x, y, 0)
			same_geography = same_geography and (tile == WorldTypes.Tile.WATER) == (original.get_cell(x, y, 0) == WorldTypes.Tile.WATER)
			if tile == WorldTypes.Tile.WATER:
				if ocean[y * context.size + x] == 0:
					pools += 1
					for dy in range(-2, 3):
						for dx in range(-2, 3):
							var neighbor = world.get_cell(x + dx, y + dy, 0)
							pool_banks = pool_banks and neighbor != WorldTypes.Tile.SAND
				continue
			if tile != WorldTypes.Tile.SAND:
				continue
			sand += 1
			var cell = y * context.size + x
			for offset in TerrainGenerationContext.NEIGHBORS:
				var next = Vector2i(x, y) + offset
				if world.contains(next):
					headland_buffer = headland_buffer and raised[next.y * context.size + next.x] == 0
			if habitat.coast_distance[cell] == 0:
				var sample = ShoreProfile.survey(context.land, generated.heights, PackedByteArray(), context.size, cell, ShoreProfile.outward(context.land, context.size, cell), 1.0)
				gentle_beaches = gentle_beaches and ShoreProfile.edge(sample) == ShoreProfile.Edge.GENTLE
			clear_lower = clear_lower and (habitat.coast_distance[y * context.size + x] > 2 or not world.has_cell(x, y, WorldTypes.Layer.PLANT))
			plants += int(world.has_cell(x, y, WorldTypes.Layer.PLANT))
			supports = supports and world.content.has_flag(tile, ContentCatalog.Flag.WALKABLE) and world.content.has_flag(tile, ContentCatalog.Flag.SUPPORTS_OBJECTS)
			var nearby = false
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					if abs(dx) + abs(dy) > 6 or x + dx < 0 or y + dy < 0 or x + dx >= context.size or y + dy >= context.size:
						continue
					nearby = nearby or ocean[(y + dy) * context.size + x + dx] != 0
			coast_only = coast_only and nearby
	check(sand == reported.sand_cells, "seed %d contains exactly the reported single-material beach stretches" % seed_value)
	check(sand < context.size * context.size * 0.08, "beaches remain a sparse part of the world")
	check(same_geography and coast_only, "beaches preserve islands and remain within six cells of ocean water")
	check(gentle_beaches, "every ocean-facing beach agrees with the shared gentle-bank geometry")
	check(headland_buffer, "beach widths taper before raised headlands instead of leaving sand behind clipped coastal cells")
	check(available_coast < 50 or sandy_coast >= available_coast * 0.45, "seed %d gives sustained gentle stretches substantial beach coverage" % seed_value)
	check(pool_banks, "enclosed pools retain their original muddy/grass banks")
	pool_cells += pools
	check(clear_lower and plants <= sand * 0.02 and supports, "lower sand stays clear; upper beaches have sparse vegetation and supports construction")
	print("BEACHES_GENERATION: seed=", seed_value, "; sand=", sand, "; suitable_coast=", available_coast, "; sandy_coast=", sandy_coast, "; ms=", generated.report.timings_ms.beaches_ms)
	return sand

func _check_coherent_strands() -> void:
	var context = TerrainGenerationContext.new(32, 42, TerrainGenerationProfile.new())
	for y in range(4, 28):
		for x in range(4, 25):
			context.land[y * 32 + x] = 1
	var seeds = PackedInt32Array()
	var widths = PackedFloat32Array()
	for y in range(6, 25):
		seeds.append(y * 32 + 24)
		# A two-cell interruption is joined, a broad grassy headland survives.
		widths.append(0.0 if y in [10, 11] or (y >= 16 and y <= 22) else 3.1)
	var before = context.land.duplicate()
	var kernel = TerrainKernel.new()
	var beach = kernel.shore_band(Vector2i.ONE * 32, context.land, seeds, widths)
	check(beach[10 * 32 + 24] == 1 and beach[11 * 32 + 23] == 1, "overlapping coast stretches close narrow grass interruptions")
	check(beach[19 * 32 + 24] == 0, "broad grassy headlands survive between strands")
	check(beach[4 * 32 + 24] == 1 and beach[4 * 32 + 21] == 0, "strand ends taper into arcs instead of rectangular caps")
	check(context.land == before, "beach planning cannot extend the island into water")
	seeds.reverse()
	widths.reverse()
	check(beach == kernel.shore_band(Vector2i.ONE * 32, context.land, seeds, widths), "beach planning is independent of traversal order")
	for invalid in [-1.0, NAN, 17.0]:
		check(kernel.shore_band(Vector2i.ONE * 32, context.land, PackedInt32Array([200]), PackedFloat32Array([invalid])).is_empty(), "invalid beach widths fail closed")

func _check_profile() -> void:
	for density in [-1.0, 4.0, INF]:
		var invalid = TerrainGenerationProfile.new().snapshot()
		invalid.beach_density = density
		check(TerrainGenerationProfile.from_dictionary(invalid) == null, "invalid beach density rejected")

func _check_bathymetry() -> void:
	var context = TerrainGenerationContext.new(64, 42, TerrainGenerationProfile.new())
	context.center = Vector2i(12, 32)
	context.clearing_radius = 0
	for y in range(4, 60):
		for x in range(4, 32):
			context.land[y * 64 + x] = 1
	context.find_islands()
	var heights = PackedFloat32Array()
	heights.resize(64 * 64)
	var generated = []
	for variation in [Vector2(0.8, 0.4), Vector2(0.8, 6.0), Vector2(8.0, 0.4)]:
		for y in range(64):
			for x in range(64):
				heights[y * 64 + x] = variation.x if context.land[y * 64 + x] != 0 else -(0.5 + maxf(0.0, x - 32) * variation.y)
		var world = WorldData.new(64, 42)
		TerrainDecorationPipeline.new()._materialize(world, context)
		var before = heights.duplicate()
		BeachesPass.new().generate(TerrainGenerationRun.new(world, context, heights))
		var sand = 0
		for y in range(10, 54):
			for x in range(26, 32):
				sand += int(world.get_cell(x, y, 0) == WorldTypes.Tile.SAND)
		generated.append(sand)
		check(heights == before, "beach placement cannot modify the shared depth field")
	check(generated[0] > 20 and generated[1] == 0 and generated[2] == 0,
		"beaches need both gentle landward banks and shallow shelves; shallow water below a cliff cannot create a beach")
	for y in range(64):
		for x in range(64):
			heights[y * 64 + x] = 0.8 if context.land[y * 64 + x] != 0 else -(0.5 + maxf(0.0, x - 32) * 0.4)
	var previous = PackedByteArray()
	var previous_count = 0
	for density in [0.5, 1.0, 2.0]:
		context.profile.beach_density = density
		var world = WorldData.new(64, 42)
		TerrainDecorationPipeline.new()._materialize(world, context)
		var report = BeachesPass.new().generate(TerrainGenerationRun.new(world, context, heights))
		var sand = PackedByteArray()
		sand.resize(context.land.size())
		var includes_previous = true
		for cell in range(sand.size()):
			sand[cell] = int(world.get_cell(cell % 64, cell / 64, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.SAND)
			includes_previous = includes_previous and (previous.is_empty() or previous[cell] == 0 or sand[cell] != 0)
		check(includes_previous and report.sand_cells > previous_count, "increasing beach density extends existing strands instead of moving or deleting them")
		previous = sand
		previous_count = report.sand_cells

func _check_materials() -> void:
	var registry = ContentCatalog.new()
	var visuals = TileVisuals.new(registry)
	check(visuals.valid and visuals._terrain_blend_lookup.size() == 1296, "all supported material and gentle/steep corner combinations compile")
	var atlas = visuals.texture.get_image()
	var original: Image = load("res://asset/Tiles.png").get_image()
	original.convert(Image.FORMAT_RGBA8)
	# Object texels are deliberately repacked into albedo + normal/ramp data.
	# Terrain texels with no surface binding must preserve their exact bytes.
	var normals = visuals.object_normals.get_image()
	var surface = visuals.terrain_surface_mask.get_image()
	var grass = original.get_pixelv(TerrainBlendAtlas.GRASS_KEY)
	var unchanged = true
	for y in range(original.get_height()):
		for x in range(original.get_width()):
			if normals.get_pixel(x, y).a == 0.0:
				var expected = grass if surface.get_pixel(x, y).r > 0.5 else original.get_pixel(x, y)
				unchanged = unchanged and atlas.get_pixel(x, y) == expected
	check(unchanged, "unbound atlas texels preserve source bytes and declared meadow texels use the pure base pigment")
	var water = visuals.water_color
	var patterns: Image = load("res://asset/terrain/beach-sand.png").get_image()
	var palette = {}
	for x in range(32):
		for y in range(16):
			palette[patterns.get_pixel(x, y).to_rgba32()] = true
	for a in range(4):
		for b in range(4):
			for c in range(4):
				for d in range(4):
					var materials = [a, b, c, d]
					var land = 0
					var soil = 0
					for bit in range(4):
						land |= int(materials[bit] != 0) << bit
						soil |= int(materials[bit] == 2) << bit
					var key = TerrainBlendAtlas.key(a, b, c, d)
					var region = visuals.material_region(key, Vector2i(17, 31))
					var image = atlas.get_region(Rect2i(region))
					check(region.size == Vector2(16, 16) and Rect2(Vector2.ZERO, atlas.get_size()).encloses(region), "material corner has a valid native-pixel region")
					if materials.all(func(material): return material < 3):
						check(region == visuals.terrain_region(land, Vector2i(17, 31), soil), "all 81 original corner combinations retain their variants")
					else:
						var shore = atlas.get_region(Rect2i(visuals.terrain_region(land, Vector2i.ZERO)))
						for y in range(16):
							for x in range(16):
								check((image.get_pixel(x, y) == water) == (shore.get_pixel(x, y) == water), "sand preserves every authored water silhouette")
					if materials.all(func(material): return material >= 3):
						check(visuals.grass_mask(region).count(255) == 0, "beaches spawn no procedural grass")
						for y in range(16):
							for x in range(16):
								check(palette.has(image.get_pixel(x, y).to_rgba32()), "beaches contain only the separate sand palette")
	var world = WorldData.new(32, 1, registry)
	check(world.set_cell(8, 8, world.content.layer_for(WorldTypes.Tile.SAND), WorldTypes.Tile.SAND) == OK and world.is_walkable(Vector2i(8, 8)), "sand participates in navigation")
	check(world.set_cell(8, 8, world.content.layer_for(WorldTypes.Tile.CLEAN_FLOOR), WorldTypes.Tile.CLEAN_FLOOR) == OK, "sand supports floors")
	print("BEACHES_ATLAS: ", visuals.texture_size, "; combinations=", visuals._terrain_blend_lookup.size())
