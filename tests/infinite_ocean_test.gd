extends SceneTree

var failures = 0
var session: GameSession

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("INFINITE_OCEAN: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 120
	var started = Time.get_ticks_msec()
	_check_atlas()
	session = GameSession.new()
	root.add_child(session)
	session.set_physics_process(false)
	session.terrain_stream.set_process(false)
	check(await session.new_world(0, 12345) == OK, "unbounded world starts")
	var world = session.world
	if not world:
		quit(1)
		return
	check(world.is_ocean() and world.is_procedural() and world.regions.size() == 1, "startup materializes one region")
	var home = world.claims.home(session.local_player_id())
	var start = Vector2i(home.center[0], home.center[1])
	check(world.is_walkable(start), "home has a clear usable interior")
	check(world.contains(Vector2i(-800000000, 900000000)), "world accepts distant signed coordinates")
	check(WorldData.chunk_at(Vector2i(-1, -33)) == Vector2i(-1, -2), "chunk addressing floors negative integers")
	check(ProceduralTerrain.region_at(Vector2i(-513, -1)) == Vector2i(-2, -1), "region addressing floors negative integers")
	_check_claims(world)
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	var recipe = OceanAtlas.recipe_for(home.island, world.world_seed)
	var source = OceanTerrain.generate_island(recipe, world.world_seed, profile, world.content)
	check(source.error == OK and source.report.land_cells >= 3000, "home is a substantial connected landmass")
	_check_shape(source, recipe)
	_check_legacy_scale(source)
	_check_coast_variants()
	var region = ProceduralTerrain.region_at(start)
	OceanTerrain.clear_cache()
	var original: Dictionary = ProceduralTerrain.generate_region(region, 0, world.world_seed, profile, world.content)
	_check_legacy_vegetation(original)
	check(_digest(original) == _digest({"chunks": world.chunks}), "independent regeneration is identical, including bathymetry")
	var before = _digest(original)
	world.set_cell(start.x, start.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	var far = Vector2i(-750000000, 314159265)
	world.set_cell(far.x, far.y, 0, WorldTypes.Tile.LAND)
	world.unload_region(region)
	check(world.chunks.is_empty() and world.get_cell(far.x, far.y, 0) == WorldTypes.Tile.LAND, "unloading retains distant sparse edits")
	world.install_region(region, original)
	check(world.get_cell(start.x, start.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "home edits survive regeneration")
	_check_saves(world)
	_check_seam(world, recipe, source, profile)
	_check_camera()
	_check_navigation()
	# Ocean regions far from any land have real, varying seabed data.
	var distant = ProceduralTerrain.generate_region(Vector2i(-1400000, 900000), 0, 12345, profile, world.content)
	check(distant.error == OK and distant.chunks.size() == 256, "distant terrain generates without allocating the intervening ocean")
	check(_digest(ProceduralTerrain.generate_region(region, 0, world.world_seed, profile, world.content)) == before, "gameplay edits never change the generated baseline")
	print("INFINITE_OCEAN_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); elapsed_ms=", Time.get_ticks_msec() - started)
	quit(0 if failures == 0 else 1)

func _check_atlas() -> void:
	var broad = 0
	for seed_value in [1, 42, 12345, 7777, 934095]:
		var area = Rect2i(-40000, -40000, 80000, 80000)
		var arches = OceanAtlas.query(area, seed_value)
		check(arches == OceanAtlas.query(area, seed_value), "regional recipes are deterministic")
		check(arches.size() >= 4, "large ocean has several distinct archipelagos")
		for arch in arches:
			var homes = 0
			var small = 0
			check(arch.groups.size() >= 3 and arch.islands.size() >= 90, "natural grouping has several populated clusters and many islands")
			for group in arch.groups:
				check(group.islands.size() >= 20, "each local cluster contains many islands")
			if arch.address == Vector2i.ZERO:
				var spread = _spread_ratio(arch)
				broad += int(spread > 0.12)
				print("INFINITE_CLUSTER_SAMPLE: seed=", seed_value, "; islands=", arch.islands.size(), "; groups=", arch.groups.map(func(group): return group.islands.size()), "; spread_ratio=", spread)
			for index in [0, arch.islands.size() / 2, arch.islands.size() - 1]:
				check(OceanAtlas.recipe_for(arch.islands[index].id, seed_value) == arch.islands[index], "stable ID recovers exactly the same island")
			for island in arch.islands:
				homes += int(island.habitable)
				small += int(not island.habitable)
				for other in arch.islands:
					if island.id >= other.id:
						continue
					var gap = OceanAtlas.HOME_GAP if island.habitable and other.habitable else OceanAtlas.ISLET_GAP
					check(Vector2(island.center - other.center).length() - island.radius - other.radius >= gap - 1,
						"separate landmasses cannot be joined by short bridge hops")
			check(homes >= 2 and small >= 3, "archipelago mixes substantial islands with unclaimed islets")
			for other in arches:
				if arch.id < other.id:
					check(Vector2(arch.center - other.center).length() >= 12000, "archipelagos have long open-sea passages")
	check(broad >= 3, "most groupings spread across an area rather than following a thin chain")
	print("INFINITE_ATLAS_SEEDS: 5")

func _spread_ratio(arch: Dictionary) -> float:
	var mean = Vector2.ZERO
	for island in arch.islands:
		mean += Vector2(island.center - arch.center)
	mean /= arch.islands.size()
	var xx = 0.0
	var yy = 0.0
	var xy = 0.0
	for island in arch.islands:
		var point = Vector2(island.center - arch.center) - mean
		xx += point.x * point.x
		yy += point.y * point.y
		xy += point.x * point.y
	var trace = xx + yy
	var difference = sqrt((xx - yy) * (xx - yy) + 4.0 * xy * xy)
	return (trace - difference) / maxf(1.0, trace + difference)

func _check_legacy_scale(smaller: Dictionary) -> void:
	# Captured from version 15 before adding scale: claims and the complete
	# initial region must regenerate exactly, rather than moving saved shores.
	var fixture = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/ocean_v15.json"))
	var loaded = SaveService.decode(fixture.document)
	check(loaded.error == OK, "actual version-15 ocean save remains loadable")
	if loaded.error != OK:
		return
	var world: WorldData = loaded.world
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	check(world.generation_info.version == 15 and profile.ocean_island_scale == 1.0 and profile.ocean_coast_complexity == 0.0 and profile.ocean_cluster_layout == 0, "historical ocean defaults to original island scale and coastline")
	var arch = OceanAtlas.archipelago(Vector2i.ZERO, world.world_seed, profile.ocean_density, profile.ocean_island_scale, profile.ocean_cluster_layout)
	check(JSON.stringify(arch).sha256_text() == fixture.atlas_digest, "legacy recipes, island IDs and claim centers remain identical")
	var start: Array = world.generation_info.start
	var coords = ProceduralTerrain.region_at(Vector2i(start[0], start[1]))
	var region = ProceduralTerrain.generate_region(coords, 0, world.world_seed, profile, world.content)
	check(_digest(region) == fixture.region_digest, "legacy baseline cells, decorations and depth remain byte-identical")
	var original = OceanTerrain.generate_island(arch.islands[0], world.world_seed, profile, world.content)
	var ratio = float(smaller.report.land_cells) / original.report.land_cells
	check(ratio > 0.1 and ratio < 0.4, "new default reduces home land area substantially while keeping room to play")
	print("INFINITE_ISLAND_SIZE: original_cells=", original.report.land_cells, "; smaller_cells=", smaller.report.land_cells, "; area_ratio=", ratio)
	var missing = SaveService.encode(session.world)
	missing.world.generation.profile.erase("ocean_island_scale")
	check(SaveService.decode(missing).error == ERR_FILE_CORRUPT, "current generation requires an explicit persisted island scale")
	missing = SaveService.encode(session.world)
	missing.world.generation.profile.erase("ocean_coast_complexity")
	check(SaveService.decode(missing).error == ERR_FILE_CORRUPT, "current generation requires an explicit persisted coastline rule")
	missing = SaveService.encode(session.world)
	missing.world.generation.profile.erase("ocean_cluster_layout")
	check(SaveService.decode(missing).error == ERR_FILE_CORRUPT, "current generation requires an explicit persisted island arrangement")
	var invalid = SaveService.encode(session.world)
	invalid.world.generation.profile.ocean_island_scale = 0.0
	check(SaveService.decode(invalid).error != OK, "invalid island scale is rejected before generation")
	invalid = SaveService.encode(session.world)
	invalid.world.generation.profile.ocean_coast_complexity = 2.0
	check(SaveService.decode(invalid).error != OK, "invalid coastal complexity is rejected before generation")
	invalid = SaveService.encode(session.world)
	invalid.world.generation.profile.ocean_cluster_layout = 2
	check(SaveService.decode(invalid).error != OK, "unknown island arrangement is rejected before generation")
	var intermediate = fixture.document.duplicate(true)
	intermediate.world.generation.version = 16
	intermediate.world.generation.profile.ocean_island_scale = 0.5
	var restored = SaveService.decode(intermediate)
	check(restored.error == OK and restored.world.generation_info.profile.ocean_coast_complexity == 0.0, "version-16 scaled oceans retain their historical coastline")
	intermediate.world.generation.version = 17
	intermediate.world.generation.profile.ocean_coast_complexity = 1.0
	restored = SaveService.decode(intermediate)
	check(restored.error == OK and restored.world.generation_info.profile.ocean_cluster_layout == 0, "version-17 oceans retain their historical arrangement")

func _check_coast_variants() -> void:
	var indented = 0
	for number in [1, 42, 12345, 7777, 934095, 8675309]:
		var arch = OceanAtlas.archipelago(Vector2i.ZERO, number)
		var source = OceanTerrain.generate_island(arch.islands[0], number, TerrainGenerationProfile.new(), session.content)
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

func _check_legacy_vegetation(current: Dictionary) -> void:
	# Captured from the actual version-18 build before changing vegetation.
	var fixture = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/ocean_v18.json"))
	var loaded = SaveService.decode(fixture.document)
	check(loaded.error == OK, "version-18 ocean saves remain readable")
	if loaded.error != OK:
		return
	var world: WorldData = loaded.world
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	check(profile.vegetation_ecology == 0, "old worlds select historical vegetation rules")
	var start: Array = world.generation_info.start
	var region = ProceduralTerrain.generate_region(ProceduralTerrain.region_at(Vector2i(start[0], start[1])), 0, world.world_seed, profile, world.content)
	check(_digest(region) == fixture.region_digest, "version-18 terrain, vegetation, depth and structures regenerate byte-identically")
	check(_digest(region) != _digest(current), "new worlds use the upgraded vegetation baseline")
	var unchanged = region.chunks.keys() == current.chunks.keys()
	for coords in region.chunks:
		var old_chunk: WorldChunkData = region.chunks[coords]
		var new_chunk: WorldChunkData = current.chunks[coords]
		unchanged = unchanged and old_chunk.terrain == new_chunk.terrain and old_chunk.elevation == new_chunk.elevation
		var old_objects = old_chunk.objects.duplicate()
		var new_objects = new_chunk.objects.duplicate()
		for objects in [old_objects, new_objects]:
			for key in objects.keys():
				if key.z == WorldTypes.Layer.PLANT:
					objects.erase(key)
		unchanged = unchanged and old_objects == new_objects
	check(unchanged, "vegetation changes preserve coastlines, soil, depth, roads, ruins and farms")
	var missing = SaveService.encode(session.world)
	missing.world.generation.profile.erase("vegetation_ecology")
	check(SaveService.decode(missing).error == ERR_FILE_CORRUPT, "new worlds require their explicit vegetation rules")
	var invalid = SaveService.encode(session.world)
	invalid.world.generation.profile.vegetation_ecology = 2
	check(SaveService.decode(invalid).error != OK, "unknown vegetation rules are rejected before regeneration")

func _check_claims(world: WorldData) -> void:
	var second = "second-player".sha256_text()
	check(session.assign_home(second) == OK, "host assigns another home")
	var original = world.claims.home(second)
	check(session.assign_home(second) == OK and world.claims.home(second) == original, "returning player keeps the same island")
	check(original.island != world.claims.home(session.local_player_id()).island, "players have different home islands")
	for record in world.claims.snapshot():
		check(OceanAtlas.recipe_for(record.island, world.world_seed).habitable, "small islands are never automatically claimed")
	session.peer_players[2] = second
	var other = Vector2i(original.center[0], original.center[1])
	check(session.validate_command({"type": "place_tile", "position": original.center, "tile": WorldTypes.Tile.CLEAN_FLOOR}, 1) == ERR_UNAUTHORIZED, "host gameplay commands respect another player's territory")
	check(session.validate_command({"type": "place_tile", "position": original.center, "tile": WorldTypes.Tile.CLEAN_FLOOR}, 2) == OK, "owner can edit their home")
	check(world.contains(other), "claims use valid signed world coordinates")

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

func _check_saves(world: WorldData) -> void:
	var camera = {"position": [0.25, -0.5], "zoom": [2.0, 2.0], "origin": [-750000000, 314159264]}
	var document = SaveService.encode(world, camera, 123)
	var restored = SaveService.decode(JSON.parse_string(JSON.stringify(document)))
	check(restored.error == OK and restored.world.snapshot() == world.snapshot() and restored.camera == camera, "JSON restores claims, far edits, and camera origin")
	var directory = "user://infinite-ocean-test-" + str(OS.get_process_id())
	check(SaveService.save_game(directory, world, camera, 123) == OK, "SQLite saves the unbounded world")
	var loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.world.snapshot() == world.snapshot(), "SQLite restores claims and edits without baseline chunks")
	ModFixture.remove_tree(directory)
	var bad = document.duplicate(true)
	bad.world.claims.append(bad.world.claims[0].duplicate())
	check(SaveService.decode(bad).error != OK, "duplicate claims rejected")
	bad = document.duplicate(true)
	bad.world.claims[0].island = "0:0/9999999"
	check(SaveService.decode(bad).error != OK, "nonexistent claims rejected")
	var legacy = WorldData.new(1024, 42)
	legacy.generation_info = {"version": 14, "profile": TerrainGenerationProfile.new().snapshot(), "start": [512, 512], "streaming": ProceduralTerrain.descriptor()}
	check(SaveService.decode(SaveService.encode(legacy)).error == OK, "version-14 finite streamed worlds remain loadable")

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
		var generated = ProceduralTerrain.generate_region(coords, 0, world.world_seed, profile, world.content)
		var temporary = WorldData.new(0, world.world_seed)
		temporary.chunks.assign(generated.chunks)
		var bounds = ProceduralTerrain.region_rect(coords, 0).intersection(recipe.bounds)
		var same = true
		for y in range(bounds.position.y, bounds.end.y):
			for x in [boundary - 1, boundary]:
				if not bounds.has_point(Vector2i(x, y)):
					continue
				var local = Vector2i(x, y) - recipe.bounds.position
				for layer in range(6):
					same = same and temporary.get_cell(x, y, layer) == source.world.get_cell(local.x, local.y, layer)
				same = same and temporary.elevation_at(Vector2i(x, y)) == source.heights[local.y * source.world.map_size + local.x]
		check(same, "storage seam matches the whole island, including depth and every decoration layer")

func _check_camera() -> void:
	var camera = WorldCamera.new()
	root.add_child(camera)
	camera.set_process(false)
	camera.configure(0)
	var cell = Vector2i(-800000003, 900000007)
	camera.teleport_to_cell(cell)
	check(camera.focus_cell() == cell and camera.position.length() < 512.0, "far teleport preserves exact cell precision")
	var before = camera.focus_cell()
	camera.position += Vector2(8192.0, -8192.0)
	camera._clamp_position()
	check(camera.focus_cell() == before + Vector2i(1024, -1024), "floating-origin rebasing preserves the viewed location")
	camera.queue_free()

func _check_navigation() -> void:
	var world = WorldData.new(0)
	var start = Vector2i(-750000000, 314159265)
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
