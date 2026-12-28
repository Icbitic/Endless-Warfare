extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("INFINITE_OCEAN: " + message)

func _run() -> void:
	Engine.max_fps = 120
	var started = Time.get_ticks_msec()
	_check_atlas()
	var profile = TerrainGenerationProfile.new()
	var domain_atlas = DomainAtlas.new(12345, profile)
	var home: Dictionary = domain_atlas.candidates()[0]
	var start = Vector2i(home.center[0], home.center[1])
	var world = WorldData.new(0, 12345)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(), "start": home.center, "streaming": ProceduralTerrain.descriptor()}
	RegionFixture.install(world, OceanTerrain.generate_region(ProceduralTerrain.region_at(start), 12345, profile, world.content))
	check(world.is_walkable(start), "home has a clear usable interior")
	check(world.contains(Vector2i(-380000, 90000)) and not world.contains(Vector2i(0,98304)), "world accepts signed longitude and bounds its latitude")
	check(WorldData.chunk_at(Vector2i(-1, -33)) == Vector2i(-1, -2), "chunk addressing floors negative integers")
	check(ProceduralTerrain.region_at(Vector2i(-513, -1)) == Vector2i(-2, -1), "region addressing floors negative integers")
	var recipe = ArchipelagoAtlas.recipe_for(home.island, world.world_seed)
	var source = OceanTerrain.generate_island(recipe, world.world_seed, profile, world.content)
	check(source.error == OK and source.report.land_cells >= 3000, "home is a substantial connected landmass")
	_check_shape(source, recipe)
	_check_coast_variants()
	var region = ProceduralTerrain.region_at(start)
	OceanTerrain.clear_cache()
	var original: Dictionary = OceanTerrain.generate_region(region, world.world_seed, profile, world.content)
	check(_digest(original) == _digest({"chunks": world.chunks}), "independent regeneration is identical, including bathymetry")
	var before = _digest(original)
	world.set_cell(start.x, start.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	var far = Vector2i(-375000, 90000)
	check(world.set_cell(far.x, far.y, 0, WorldTypes.Tile.LAND) == ERR_UNAVAILABLE, "unloaded terrain cannot acquire client-only persistent edits")
	RegionFixture.unload(world, region)
	check(world.chunks.is_empty(), "unloading discards presentation chunks")
	RegionFixture.install(world, original)
	check(world.get_cell(start.x, start.y, 2) != WorldTypes.Tile.CLEAN_FLOOR, "regeneration has no client-side edit replay")
	_check_seam(world, recipe, source, profile)
	_check_camera()
	_check_navigation()
	# Ocean regions far from any land have real, varying seabed data.
	var distant = OceanTerrain.generate_region(Vector2i(-730, 175), 12345, profile, world.content)
	check(distant.error == OK and distant.chunks.size() == 256, "distant terrain generates without allocating the intervening ocean")
	check(_digest(OceanTerrain.generate_region(region, world.world_seed, profile, world.content)) == before, "gameplay edits never change the generated baseline")
	print("INFINITE_OCEAN_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); elapsed_ms=", Time.get_ticks_msec() - started)
	quit(0 if failures == 0 else 1)

func _check_atlas() -> void:
	var broad = 0
	for seed_value in [1, 42, 12345, 7777, 934095]:
		var area = Rect2i(-40000, -40000, 80000, 80000)
		var arches = ArchipelagoAtlas.query(area, seed_value)
		check(arches == ArchipelagoAtlas.query(area, seed_value), "regional recipes are deterministic")
		check(arches.size() >= 4, "large ocean has several distinct archipelagos")
		for arch in arches:
			check(arch.groups.size() >= 2 and arch.landforms.size() >= 50, "regional geography contains many islands in distinct neighborhoods")
			for group in arch.groups:
				check(not group.islands.is_empty(), "published neighborhoods contain real sea-level components")
			var radius_sum = 0.0
			var homes = 0
			for island in arch.landforms:
				radius_sum += island.radius
				homes += int(island.habitable)
				check(arch.bounds.encloses(island.bounds), "whole island supports stay inside the bounded archipelago")
			check(radius_sum / arch.landforms.size() >= 60.0, "larger average islands include substantial medium landmasses")
			check(homes >= 12, "many substantial islands can host players")
			if arch.address == Vector2i.ZERO:
				var spread = _spread_ratio(arch)
				broad += int(spread > 0.12)
				print("INFINITE_CLUSTER_SAMPLE: seed=", seed_value, "; islands=", arch.landforms.size(), "; groups=", arch.groups.map(func(group): return group.islands.size()), "; mean_radius=", radius_sum / arch.landforms.size(), "; spread_ratio=", spread)
				for index in [0, arch.landforms.size() / 2, arch.landforms.size() - 1]:
					var island: Dictionary = arch.landforms[index]
					check(ArchipelagoAtlas.recipe_for(island.id, seed_value) == island, "stable ID recovers exactly the same island")
					check(arch in ArchipelagoAtlas.query(Rect2i(island.center, Vector2i.ONE), seed_value), "local queries recover features despite anchor jitter")
				var occupied = {}
				for island in arch.islands:
					for chunk in island.chunks:
						check(not occupied.has(chunk), "substantial islands never share a reserved chunk")
						occupied[chunk] = island.id

			for other in arches:
				if arch.id < other.id:
					check(Vector2(arch.center - other.center).length() >= WorldRegionPlanner.MIN_SEPARATION, "archipelagos have long open-sea passages")
	check(broad >= 3, "broad groupings remain common")
	# Geometry, rather than parameter labels, must demonstrate varied arrangements.
	var low = 1.0
	var high = 0.0
	for seed_value in [1, 42, 12345, 991, 19281, 30847]:
		var spread = _spread_ratio(ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value))
		low = minf(low, spread)
		high = maxf(high, spread)
	check(low < 0.25 and high > 0.40, "actual layouts include elongated provinces and broad island seas")
	print("INFINITE_ATLAS_SEEDS: 11")

func _spread_ratio(arch: Dictionary) -> float:
	var mean = Vector2.ZERO
	for island in arch.landforms:
		mean += Vector2(island.center - arch.center)
	mean /= arch.landforms.size()
	var xx = 0.0
	var yy = 0.0
	var xy = 0.0
	for island in arch.landforms:
		var point = Vector2(island.center - arch.center) - mean
		xx += point.x * point.x
		yy += point.y * point.y
		xy += point.x * point.y
	var trace = xx + yy
	var difference = sqrt((xx - yy) * (xx - yy) + 4.0 * xy * xy)
	return (trace - difference) / maxf(1.0, trace + difference)

func _check_coast_variants() -> void:
	var indented = 0
	for number in [1, 42, 12345, 7777, 934095, 8675309]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, number)
		var recipe: Dictionary = arch.landforms[0]
		for island in arch.landforms:
			if island.land_samples > recipe.land_samples:
				recipe = island
		var source = OceanTerrain.generate_island(recipe, number, TerrainGenerationProfile.new(), ContentCatalog.built_in(), arch)
		check(source.error == OK and source.report.islands.size() == 1 and source.report.land_cells >= 2000, "varied home islands remain useful connected landmasses")
		var world: WorldData = source.world
		var boundary = PackedVector2Array()
		var perimeter = 0
		for y in range(1, world.map_size - 1):
			for x in range(1, world.map_size - 1):
				if world.get_cell(x, y, 0) == WorldTypes.Tile.WATER:
					continue
				var edges = 0
				for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					edges += int(world.get_cell(x + offset.x, y + offset.y, 0) == WorldTypes.Tile.WATER)
				perimeter += edges
				if edges > 0:
					boundary.append(Vector2(x, y))
		var hull = Geometry2D.convex_hull(boundary)
		var hull_area = 0.0
		for index in range(hull.size() - 1):
			hull_area += hull[index].cross(hull[index + 1]) * 0.5
		var concavity = 1.0 - source.report.land_cells / absf(hull_area)
		indented += int(concavity > 0.14)
		check(perimeter < source.report.land_cells * 0.6, "coast detail leaves substantial land instead of pixel fragments")
		print("INFINITE_COAST_SAMPLE: seed=", number, "; land=", source.report.land_cells, "; concavity=", concavity, "; perimeter=", perimeter)
	check(indented >= 4, "most islands have substantial bays and peninsulas instead of convex blobs")

func _check_shape(source: Dictionary, recipe: Dictionary) -> void:
	var low = INF
	var high = -INF
	var positive = 0
	for value in source.heights:
		low = minf(low, value)
		high = maxf(high, value)
		positive += int(value > 0.0)
	check(low < -10.0 and high > 20.0 and positive == source.report.land_cells, "land and water share a consistent elevation field")
	check(source.report.islands.size() == 1, "named island is a connected landmass")
	var shape: Rect2i = source.report.islands[0].bounds
	check(shape.position.x > 0 and shape.position.y > 0 and shape.end.x < recipe.bounds.size.x and shape.end.y < recipe.bounds.size.y, "feature support never crops the coastline")
	print("INFINITE_HOME_SAMPLE: cells=", positive, "; elevation=", low, "..", high, "; bounds=", shape)

func _check_seam(world: WorldData, recipe: Dictionary, source: Dictionary, profile: TerrainGenerationProfile) -> void:
	var start: Vector2i = recipe.center
	var current = ProceduralTerrain.region_at(start)
	var boundary = current.x * ProceduralTerrain.REGION_SIZE
	if boundary <= recipe.bounds.position.x:
		boundary += ProceduralTerrain.REGION_SIZE
	if boundary >= recipe.bounds.end.x:
		return
	var left_coords = ProceduralTerrain.region_at(Vector2i(boundary - 1, start.y))
	var right_coords = left_coords + Vector2i.RIGHT
	for coords in [left_coords, right_coords]:
		var generated = OceanTerrain.generate_region(coords, world.world_seed, profile, world.content)
		var temporary = WorldData.new(0, world.world_seed)
		temporary.chunks.assign(generated.chunks)
		var bounds = ProceduralTerrain.region_rect(coords).intersection(recipe.bounds)
		var same = true
		for y in range(bounds.position.y, bounds.end.y):
			for x in [boundary - 1, boundary]:
				if not bounds.has_point(Vector2i(x, y)) or WorldData.chunk_at(Vector2i(x, y)) not in recipe.chunks:
					continue
				var local = Vector2i(x, y) - recipe.bounds.position
				for layer in range(WorldTypes.LAYER_COUNT):
					same = same and temporary.get_cell(x, y, layer) == source.world.get_cell(local.x, local.y, layer)
				same = same and temporary.elevation_at(Vector2i(x, y)) == source.heights[local.y * source.world.map_size + local.x]
		check(same, "storage seam matches the whole island, including depth and every decoration layer")

func _check_camera() -> void:
	var camera = WorldCamera.new()
	root.add_child(camera)
	camera.set_process(false)
	camera.configure(0)
	var cell = Vector2i(-380003, 90007)
	camera.teleport_to_cell(cell)
	check(camera.focus_cell() == cell and camera.position.length() < 512.0, "far teleport preserves exact cell precision")
	var before = camera.focus_cell()
	camera.position += Vector2(8192.0, -8192.0)
	camera._clamp_position()
	check(camera.focus_cell() == before + Vector2i(1024, -1024), "floating-origin rebasing preserves the viewed location")
	camera.queue_free()

func _check_navigation() -> void:
	var world = WorldData.new(0)
	var start = Vector2i(-375000, 90000)
	for step in range(12):
		world.set_cell(start.x + step, start.y, 0, WorldTypes.Tile.LAND)
	var navigation = WorldPathfinder.new()
	navigation.bind_world(world)
	check(navigation.find_path(start, -start).error == ERR_OUT_OF_MEMORY, "huge paths reject before region-area overflow or allocation")
	var result = navigation.find_path(start, start + Vector2i(11, 0))
	check(result.error == OK and result.cells.size() == 12, "far navigation retains every consecutive integer cell")
	if result.error == OK:
		for step in range(12):
			check(result.cells[step] == start + Vector2i(step, 0), "path cells preserve large coordinate precision")
			check(result.path[step] == Vector2(result.cells[step] - result.origin) + Vector2(0.5, 0.5), "path points preserve local subcell precision")

func _digest(result: Dictionary) -> String:
	var keys = result.chunks.keys()
	keys.sort()
	var records = []
	for coords in keys:
		var chunk: WorldChunkData = result.chunks[coords]
		records.append([chunk.snapshot(coords), Array(chunk.elevation)])
	return JSON.stringify(records).sha256_text()
