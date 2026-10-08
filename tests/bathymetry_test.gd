extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BATHYMETRY: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var profile = TerrainGenerationProfile.new()
	var content = ContentRegistry.built_in()
	var low = INF
	var high = -INF
	var max_step = 0.0
	for seed_value in [1, 42, 12345]:
		var arch = OceanAtlas.archipelago(Vector2i.ZERO, seed_value)
		var field = OceanElevation.new(seed_value, [arch])
		var center: Vector2i = arch.islands[0].center
		check(field.seabed(center) > -180.0, "an island cluster rises from a shallow shelf")
		var previous = field.seabed(arch.center + Vector2i(0, 3800))
		for y in range(3801, 16000, 16):
			var value = field.seabed(arch.center + Vector2i(0, y))
			low = minf(low, value)
			high = maxf(high, value)
			max_step = maxf(max_step, absf(value - previous))
			previous = value
		var source = OceanTerrain.generate_island(arch.islands[0], seed_value, profile, content, arch)
		var world: WorldData = source.world
		var shore_samples = 0
		var ocean = BeachesPass.ocean_mask(_context(source, profile))
		for y in range(world.map_size):
			for x in range(world.map_size):
				var index = y * world.map_size + x
				var height: float = source.heights[index]
				check((height > 0.0) == (world.get_cell(x, y, 0) != WorldTypes.Tile.WATER), "final terrain and sea-level sign agree")
				if x == 0 or y == 0 or x == world.map_size - 1 or y == world.map_size - 1:
					check(is_equal_approx(height, field.seabed(arch.islands[0].bounds.position + Vector2i(x, y))), "feature perimeter meets the unmodified regional seabed")
				if world.get_cell(x, y, 0) != WorldTypes.Tile.WATER:
					continue
				for offset in TerrainGenerationContext.NEIGHBORS:
					var next = Vector2i(x, y) + offset
					if world.contains(next) and world.get_cell(next.x, next.y, 0) != WorldTypes.Tile.WATER:
						shore_samples += 1
						check(height >= -1.6, "shore water is shallow after final coast cleanup")
						break
				if ocean[index] == 0:
					check(height >= -12.0, "enclosed pools have a shallow bottom")
		check(shore_samples > 100, "coast-depth checks cover real bays, peninsulas and pool banks")
	# Regions and caches sample the same global grid even at negative and very
	# distant addresses. Query ordering must not introduce seams or stale fields.
	for base in [Vector2i(-513, -513), Vector2i(-750000000, 314159264), Vector2i(999999400, -999999900)]:
		var area = Rect2i(base, Vector2i(32, 32))
		var first = OceanElevation.new(12345, OceanAtlas.query(area.grow(16), 12345))
		var second = OceanElevation.new(12345, OceanAtlas.query(area.grow(512), 12345))
		for offset in range(32):
			var point = base + Vector2i(offset, 15)
			check(first.seabed(point) == second.seabed(point), "neighboring requests agree across signed grid and feature boundaries")
	check(low < -1200.0 and high - low > 300.0, "open ocean has substantial, varied deep basins")
	check(max_step < 32.0, "deep-ocean gradients remain smooth between samples")
	_check_cache()
	print("BATHYMETRY_RESULT: ", "PASS" if failures == 0 else "FAIL", "; basin_range=", low, "..", high, "; max_step_per_16_cells=", max_step)
	quit(0 if failures == 0 else 1)

func _context(source: Dictionary, profile: TerrainGenerationProfile) -> TerrainGenerationContext:
	var context = TerrainGenerationContext.new(source.world, profile)
	for index in range(context.land.size()):
		context.land[index] = int(source.heights[index] > 0.0)
	return context

func _check_cache() -> void:
	OceanTerrain.clear_cache()
	var heights = PackedFloat32Array()
	heights.resize(200000)
	for index in range(10):
		OceanFeatureCache.store("fixture-%d" % index, {"heights": heights})
	var stats = OceanFeatureCache.stats()
	check(stats.cells <= stats.capacity and stats.features < 10, "feature memory stays bounded under eviction pressure")
	check(OceanFeatureCache.find("fixture-0").is_empty() and not OceanFeatureCache.find("fixture-9").is_empty(), "feature eviction retains recently generated baselines")
	OceanTerrain.clear_cache()
