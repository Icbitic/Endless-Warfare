extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BATHYMETRY: " + message)

func _run() -> void:
	var profile = TerrainGenerationProfile.new()
	var content = ContentCatalog.built_in()
	var low = INF
	var high = -INF
	var max_step = 0.0
	for seed_value in [1, 42, 12345]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
		var field = OceanElevation.new(seed_value, [arch])
		var center: Vector2i = arch.islands[0].center
		check(field.seabed(center) > -180.0, "an island cluster rises from a shallow shelf")
		var previous = field.seabed(arch.center + Vector2i(0, WorldRegionPlanner.REACH))
		for y in range(WorldRegionPlanner.REACH + 1, WorldRegionPlanner.CELL_SPAN, 16):
			var value = field.seabed(arch.center + Vector2i(0, y))
			low = minf(low, value)
			high = maxf(high, value)
			max_step = maxf(max_step, absf(value - previous))
			previous = value
		var source = OceanTerrain.generate_island(arch.islands[0], seed_value, profile, content, arch)
		var world: WorldData = source.world
		var shore_samples = 0
		var ocean = _context(source, profile).ocean_water()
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
						check(height >= -3.4, "finished shoreline depth remains bounded while allowing steep banks")
						break
				if ocean[index] == 0:
					check(height >= -12.0, "enclosed pools have a shallow bottom")
		check(shore_samples > 100, "coast-depth checks cover real bays, peninsulas and pool banks")
	# Regions and caches sample the same global grid even at negative and very
	# distant addresses. Query ordering must not introduce seams or stale fields.
	for base in [Vector2i(-513, -513), Vector2i(-750000000, 314159264), Vector2i(999999400, -999999900)]:
		var area = Rect2i(base, Vector2i(32, 32))
		var first = OceanElevation.new(12345, ArchipelagoAtlas.query(area.grow(WorldEnvironmentSampler.SAMPLE_MARGIN), 12345))
		var second = OceanElevation.new(12345, ArchipelagoAtlas.query(area.grow(512), 12345))
		for offset in range(32):
			var point = base + Vector2i(offset, 15)
			check(first.seabed(point) == second.seabed(point), "neighboring requests agree across signed grid and feature boundaries")
	check(low < -1200.0 and high - low > 300.0, "open ocean has substantial, varied deep basins")
	check(max_step < 32.0, "deep-ocean gradients remain smooth between samples")
	_check_native_grids()
	_check_elevation_curves()
	_check_coast_detail()
	_check_warped_identity()
	_check_native_geometry()
	_check_coastal_profiles()
	_check_submerged_shoals()
	_check_final_domain_depth()
	print("BATHYMETRY_RESULT: ", "PASS" if failures == 0 else "FAIL", "; basin_range=", low, "..", high, "; max_step_per_16_cells=", max_step)
	quit(0 if failures == 0 else 1)

func _check_elevation_curves() -> void:
	# Unequal slopes expose coarse-grid kinks without noise or shore finishing.
	# All heights exceed the fine-detail band; inspect the real shared sampler.
	var knots = PackedFloat32Array([80, 95, 180, 160, 360, 430, 390, 600, 650])
	var heights = PackedFloat32Array()
	var features = PackedInt32Array()
	for y in range(9):
		for x in range(9):
			heights.append(knots[x] + knots[y] * 0.5)
			features.append(1)
	var origin = Vector2i(-96, -128)
	var arch = {"seed": 1, "field_origin": origin, "field_size": Vector2i(9, 9),
		"center": Vector2i.ZERO, "reach": 4096, "elevation": heights, "field_features": features}
	var kernel = TerrainKernel.new()
	var max_kink = 0.0
	for axis in [Vector2i.RIGHT, Vector2i.DOWN]:
		for knot in range(2, 7):
			var point = origin + (axis * knot + Vector2i(axis.y, axis.x) * 3) * 16
			var row = kernel.elevation_grid(point - axis * 3, Vector2i(7, 1) if axis.x else Vector2i(1, 7), 1, [arch])
			# Third-order one-sided derivatives are exact for a cubic segment.
			var left = (11.0 * row[3] - 18.0 * row[2] + 9.0 * row[1] - 2.0 * row[0]) / 6.0
			var right = (-11.0 * row[3] + 18.0 * row[4] - 9.0 * row[5] + 2.0 * row[6]) / 6.0
			max_kink = maxf(max_kink, absf(left - right))
	check(max_kink < 0.002, "elevation gradients join continuously across coarse grid lines on both axes")
	var sampled = kernel.elevation_grid(origin, Vector2i(113, 113), 1, [arch])
	var bounded = true
	var exact = true
	for y in range(113):
		for x in range(113):
			var cell = (y / 16) * 9 + x / 16
			var low = minf(minf(heights[cell], heights[cell + 1]), minf(heights[cell + 9], heights[cell + 10]))
			var high = maxf(maxf(heights[cell], heights[cell + 1]), maxf(heights[cell + 9], heights[cell + 10]))
			var value = sampled[y * 113 + x]
			bounded = bounded and value >= low - 0.0001 and value <= high + 0.0001
			if x % 16 == 0 and y % 16 == 0:
				exact = exact and value == heights[cell]
	check(bounded and exact, "curved elevation preserves lattice heights and never overshoots its enclosing samples")
	# A submerged interval flanked by high peaks must remain water. Unbounded
	# cubic interpolation can invent land here, breaking island reservations.
	for y in range(9):
		for x in range(9):
			heights[y * 9 + x] = -80.0 if x in [3, 4] else 400.0
	arch.elevation = heights
	var channel = kernel.elevation_grid(origin + Vector2i(48, 48), Vector2i(17, 1), 1, [arch])
	var submerged = true
	for value in channel:
		submerged = submerged and value <= -79.999
	check(submerged, "curving the depth field cannot raise a submerged channel into a phantom island")
	print("ELEVATION_CURVES: max_grid_gradient_jump=", max_kink)

func _check_coast_detail() -> void:
	# The same originally straight contour at very different slopes. Fine
	# coastline detail must remain visible on steep banks, without cutting the
	# finished land mask or depending on the grid query's origin/order.
	var spans = []
	for gradient in [0.7, 4.0, 12.0, 128.0]:
		var heights = PackedFloat32Array()
		var features = PackedInt32Array()
		for y in range(9):
			for x in range(9):
				heights.append((40.0 - x * 16.0) * gradient)
				features.append(1 if x * 16 < 40 else 0)
		var arch = {"seed": 42, "field_origin": Vector2i.ZERO, "field_size": Vector2i(9, 9),
			"center": Vector2i(32, 64), "reach": 4096, "elevation": heights, "field_features": features}
		var kernel = TerrainKernel.new()
		var grid = kernel.elevation_grid(Vector2i(24, 16), Vector2i(33, 96), 42, [arch])
		var low = 1000
		var high = -1000
		for y in range(96):
			var coast = -1
			for x in range(33):
				if grid[y * 33 + x] > 0.0:
					coast = 24 + x
			low = mini(low, coast)
			high = maxi(high, coast)
		var row = kernel.elevation_grid(Vector2i(24, 63), Vector2i(33, 1), 42, [arch])
		check(row == grid.slice(47 * 33, 48 * 33), "coastal detail agrees between independent regional queries")
		check(high - low >= 3 and low >= 31 and high <= 48, "fine shoreline bends remain visible and bounded on both gentle and steep slopes")
		spans.append(high - low)
	print("COAST_DETAIL: contour_spans=", spans)

func _check_warped_identity() -> void:
	# Put sea level just before a coarse identity boundary. Detail must bend
	# across that line, with the SAME height and island ID on both sides. The
	# old height perturbation cut every outward bend at the empty apron.
	var kernel = TerrainKernel.new()
	for axis in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var heights = PackedFloat32Array()
		var features = PackedInt32Array()
		for y in range(17):
			for x in range(17):
				var coordinate = x if axis.x else y
				var sea_level = 47.5 if axis.x + axis.y > 0 else 32.5
				var height = (sea_level - coordinate * 16.0) * (axis.x + axis.y)
				heights.append(height)
				features.append(1 if height > 0.0 else 0)
		var local = Rect2i(24, 24, 201, 201)
		var reference = PackedFloat32Array()
		for origin in [Vector2i.ZERO, Vector2i(-999999904, 999999648)]:
			var arch = {"seed": 42, "field_origin": origin, "field_size": Vector2i(17, 17),
				"center": origin + Vector2i(128, 128), "reach": 4096, "elevation": heights, "field_features": features}
			var bounds = Rect2i(origin + local.position, local.size)
			var regional = kernel.elevation_grid(bounds.position, bounds.size, 42, [arch])
			var island = kernel.island_grid({"bounds": bounds, "code": 1}, 42, [arch], 1.0)
			var identities = kernel.feature_grid(bounds.position, bounds.size, [arch])
			var crossed = 0
			var intact = true
			for index in range(regional.size()):
				if regional[index] <= 0.0:
					continue
				intact = intact and regional[index] == island[index] and identities[index] == 1
				var coordinate = (index % local.size.x + local.position.x) if axis.x else (index / local.size.x + local.position.y)
				if (coordinate >= 48 if axis.x + axis.y > 0 else coordinate <= 32):
					crossed += 1
			check(intact and crossed > 0, "all coast orientations cross coarse identity aprons without clipping or losing their island")
			if reference.is_empty():
				reference = regional
			else:
				check(regional == reference, "warped coasts retain tile precision at distant signed world coordinates")

func _context(source: Dictionary, profile: TerrainGenerationProfile) -> TerrainGenerationContext:
	var context = TerrainGenerationContext.new(source.world.map_size, source.world.world_seed, profile)
	for index in range(context.land.size()):
		context.land[index] = int(source.heights[index] > 0.0)
	return context

func _check_native_geometry() -> void:
	var kernel = TerrainKernel.new()
	var size = Vector2i(9, 9)
	var land = PackedByteArray()
	land.resize(81)
	land[0] = 1
	for y in range(2, 7):
		for x in range(2, 7):
			land[y * 9 + x] = 1
	land[4 * 9 + 4] = 0
	var topology = kernel.land_topology(size, land, Vector2i(4, 3))
	check(topology.islands.size() == 2 and topology.land_cells == 25 and topology.mainland_cells == 24,
		"native topology separates an outlying islet and a ring island")
	check(topology.islands[1].bounds == Rect2i(2, 2, 5, 5) and topology.shores.size() == 21,
		"native bounds and shores include the enclosed pool bank")
	check(topology.island_ids[4 * 9 + 4] == -1 and topology.mainland[3 * 9 + 4] == 1,
		"pool water remains outside the connected mainland")
	var ocean = kernel.ocean_grid(size, land)
	check(ocean.count(1) == 55 and ocean[0] == 0 and ocean[4 * 9 + 4] == 0,
		"all exterior border water is ocean while border land and pools remain excluded")
	var heights = PackedFloat32Array()
	heights.resize(81)
	for cell in range(81):
		heights[cell] = 20.0 if land[cell] else -800.0
	var depths = kernel.coast_profile_grid(size, heights, land, ocean, 4)
	check(depths[4 * 9 + 7] > -3.4 and depths[4 * 9 + 7] < -3.0 and depths[4 * 9 + 4] > -12.0,
		"native coast depth retains steep relief and bounded pool bottoms")
	check(depths[8 * 9 + 8] == -800.0 and depths[3 * 9 + 4] == 5.0 and heights[4 * 9 + 7] == -800.0 and heights[3 * 9 + 4] == 20.0,
		"native finishing weathers coastal relief without changing its sign, deep feature edges or input buffer")
	var column = kernel.land_topology(Vector2i(1, 3), PackedByteArray([1, 1, 1]), Vector2i(0, 1))
	check(column.islands.size() == 1 and column.mainland_cells == 3, "single-column grids retain vertical connectivity")
	var authored = PackedByteArray()
	authored.resize(2048 * 1024)
	authored.fill(1)
	var large = kernel.land_topology(Vector2i(2048, 1024), authored, Vector2i(1024, 512))
	check(large.islands.size() == 1 and large.mainland_cells == authored.size(), "handcrafted connectivity supports grids larger than island height batches")
	authored.fill(0)
	check(kernel.ocean_grid(Vector2i(2048, 1024), authored).count(1) == authored.size(), "handcrafted exterior-ocean scans retain the full supported grid")
	check(kernel.land_topology(size, PackedByteArray([1]), Vector2i.ZERO).is_empty()
		and kernel.ocean_grid(Vector2i.ZERO, land).is_empty()
		and kernel.coast_profile_grid(size, heights, land, ocean, 0).is_empty(),
		"native geometry rejects malformed and unbounded requests")

func _check_coastal_profiles() -> void:
	# The same land outline over two distinct regional gradients must not finish
	# as the same shallow collar. No decoration/noise can supply this difference.
	var size = Vector2i(96, 96)
	var land = PackedByteArray()
	land.resize(size.x * size.y)
	var ocean = land.duplicate()
	for y in range(size.y):
		for x in range(size.x):
			land[y * size.x + x] = int(x < 32)
			ocean[y * size.x + x] = int(x >= 32)
	var depths = []
	for gradient in [0.4, 24.0]:
		var heights = PackedFloat32Array()
		for y in range(size.y):
			for x in range(size.x):
				heights.append((31.5 - x) * gradient)
		var finished = TerrainKernel.new().coast_profile_grid(size, heights, land, ocean, 48)
		depths.append(finished)
		check(finished[48 * size.x + 16] == heights[48 * size.x + 16] and finished[48 * size.x + 95] == heights[48 * size.x + 95], "coastal profiles preserve the island interior and meet regional ocean at the sampling boundary")
		check(finished[48 * size.x + 31] == heights[48 * size.x + 31] * 0.25, "moderate coasts acquire a low landward apron in the same signed field as underwater slopes")
	check(-depths[0][48 * size.x + 32] < 0.3 and -depths[1][48 * size.x + 32] > 2.0, "gentle beach and steep bank have distinct depths at the very first water cell")
	check(-depths[1][48 * size.x + 36] > -depths[0][48 * size.x + 36] * 8.0, "regional slope variation continues offshore instead of becoming a uniform beach skirt")

func _check_native_grids() -> void:
	var kernel = TerrainKernel.new()
	for origin in [Vector2i(-513, -513), Vector2i(-750000000, 314159264)]:
		var coarse = kernel.seabed_grid(origin, Vector2i(8, 4), 12345, [], 32)
		for y in range(4):
			for x in range(8):
				var exact = kernel.seabed_grid(origin + Vector2i(x, y) * 32, Vector2i.ONE, 12345, [])
				check(coarse[y * 8 + x] == exact[0], "coarse native bathymetry samples the same global depth field")
	check(kernel.seabed_grid(Vector2i.ZERO, Vector2i.ONE, 12345, [], 0).is_empty(), "native depth batches reject invalid sampling strides")
	var sources = PackedByteArray()
	sources.resize(81)
	sources[4 * 9 + 4] = 1
	var distances = kernel.distance_grid(Vector2i(9, 9), sources, 4)
	check(distances[4 * 9 + 4] == 0.0 and distances[4 * 9 + 8] == 4.0, "native distance field retains sources and exact axial distances")
	check(is_equal_approx(distances[6 * 9 + 7], sqrt(13.0)), "native shore distances are Euclidean rather than grid-walking distances")
	check(distances[0] > 4.0, "native distances beyond the requested range remain outside the belt")
	check(kernel.distance_grid(Vector2i(8, 8), sources, 4).is_empty(), "native distance batches reject a mismatched source mask")

func _check_submerged_shoals() -> void:
	# Rejected islands and submerged peaks remain bathymetric relief, but cannot
	# look almost exposed in passages far from any accepted island or islet.
	var kernel = TerrainKernel.new()
	var inspected = 0
	for seed_value in [1, 42, 12345, 99]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
		var land = kernel.land_mask(arch.elevation)
		var distances = kernel.distance_grid(arch.field_size, land, 6)
		check(arch.elevation[0] == kernel.elevation_grid(arch.field_origin, Vector2i.ONE, seed_value, [])[0],
			"shoal finishing leaves the deep regional perimeter exactly equal to the shared ocean background")
		var submerged = true
		for cell in range(land.size()):
			if land[cell] == 0 and distances[cell] >= 6.0:
				submerged = submerged and arch.elevation[cell] <= -64.0
				inspected += 1
		check(submerged, "unsupported shoals are deeply submerged outside the island/islet coastal apron")
	check(inspected > 10000, "offshore regression covers extensive production ocean across four seeds")
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, 12345)
	var source = WorldEnvironmentSampler.sample(Vector2i(1344, -2448), Vector2i.ONE, 12345, TerrainGenerationProfile.new(), [arch])
	check(source.heights[0] <= -63.0, "the reported phantom shoal stays submerged in the final composed depth field")
	print("SUBMERGED_SHOALS: verified_samples=", inspected, "; former_peak_depth=", -source.heights[0])

func _check_final_domain_depth() -> void:
	var seed_value = 12345
	var profile = TerrainGenerationProfile.new()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
	var field = OceanElevation.new(seed_value, [arch], profile)
	# Islands are contours of the shared signed field, not separate uplift
	# stamps. Finishing pools and coasts must also reach domain bathymetry.
	var recipe: Dictionary = arch.islands[0]
	check(TerrainKernel.new().elevation_grid(recipe.center, Vector2i.ONE, seed_value, [arch])[0] > 0.0,
		"the shared regional field already contains the island interior")
	var source = OceanTerrain.generate_island(recipe, seed_value, profile, ContentCatalog.built_in(), arch)
	var local_arch = arch.duplicate()
	local_arch.islands = [recipe]
	local_arch.landforms = [recipe]
	var bounds = WorldTypes.chunk_footprint(recipe.bounds).grow(3)
	var depths: PackedFloat32Array = DomainEnvelope.geography(bounds, seed_value, [local_arch], profile).depths
	var lifted = false
	for y in range(bounds.size.y):
		for x in range(bounds.size.x):
			var expected = 0.0
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var point = (bounds.position + Vector2i(x + dx, y + dy)) * 32 + Vector2i(16, 16)
					var height = field.seabed(point)
					if recipe.bounds.has_point(point) and ArchipelagoAtlas.landform_at(arch, point) in [0, recipe.code]:
						var local: Vector2i = point - recipe.bounds.position
						height = source.heights[local.y * recipe.bounds.size.x + local.x] if ArchipelagoAtlas.landform_at(arch, point) == recipe.code else maxf(height, source.heights[local.y * recipe.bounds.size.x + local.x])
						lifted = lifted or height > field.seabed(point) + 10.0
						if ArchipelagoAtlas.landform_at(arch, point) == recipe.code:
							check(field.height(point, recipe) == height, "authoring height samples match the finished streamed island")
					expected += maxf(0.0, -height)
			check(is_equal_approx(depths[y * bounds.size.x + x], expected / 25.0), "domain depth is the smoothed final terrain, including submerged slopes and land clamping")
	check(lifted, "finished land contributes zero water depth to domain allocation")
	var half = Rect2i(bounds.position + Vector2i(bounds.size.x / 2, 0), Vector2i(bounds.size.x - bounds.size.x / 2, bounds.size.y))
	var split: PackedFloat32Array = DomainEnvelope.geography(half, seed_value, [local_arch], profile).depths
	for y in range(half.size.y):
		for x in range(half.size.x):
			check(split[y * half.size.x + x] == depths[y * bounds.size.x + x + half.position.x - bounds.position.x], "finished-island depth smoothing has no request-boundary seams")
