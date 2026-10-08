extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("OCEAN: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var first = _generate(512, 12345)
	var repeated = _generate(512, 12345)
	check(first.snapshot() == repeated.snapshot(), "same seed reproduces every ocean cell and geography record")
	var profile = TerrainGenerationProfile.new()
	profile.tree_density = 0.0
	profile.bush_density = 0.0
	profile.ruin_density = 0.0
	profile.farm_density = 0.0
	var undecorated = _generate(512, 12345, profile)
	check(first.generation_info.geography == undecorated.generation_info.geography, "decorations cannot move islands or change their grouping")
	check(_terrain(first) == _terrain(undecorated), "decorations preserve every ground cell")
	_generate(513, 42)
	_generate(1024, 12345)
	_generate(1024, 42)
	profile.coast_roughness = 0.8
	profile.starting_clearance = 32
	profile.ocean_density = 2.0
	_generate(512, 2147483647, profile)
	_check_layout_scale()
	_check_persistence(first)
	_check_untrusted(first)
	# Historical version-12 worlds retain the old geography and old defaults.
	var old_profile = TerrainGenerationProfile.new()
	old_profile.ocean_density = 0.0
	var old = WorldData.new(512, 42)
	check(TerrainGenerator.new().generate(old, old_profile) == OK, "compact layout remains an explicit profile option")
	var document = SaveService.encode(old)
	document.world.generation.version = 12
	document.world.generation.profile.erase("ocean_density")
	var restored = SaveService.decode(JSON.parse_string(JSON.stringify(document)))
	check(restored.error == OK and restored.world.snapshot().chunks == old.snapshot().chunks, "version-12 worlds load without regenerating any stored cells")
	if restored.error == OK:
		check(restored.world.generation_info.profile.ocean_density == 0.0 and not restored.world.generation_info.has("geography"), "historical saves do not silently acquire ocean regions")
	print("OCEAN_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _generate(size: int, seed_value: int, profile: TerrainGenerationProfile = null) -> WorldData:
	var generator = TerrainGenerator.new()
	var world = WorldData.new(size, seed_value)
	var started = Time.get_ticks_msec()
	check(generator.generate(world, profile) == OK, "ocean generates")
	var geography: Dictionary = world.generation_info.get("geography", {})
	check(OceanGeography.valid(geography, size), "bounded hierarchy validates")
	if geography.is_empty():
		return world
	check(geography.archipelagos.size() >= 2, "world contains multiple archipelagos")
	check(geography.island_groups.size() >= geography.archipelagos.size() * 2, "each archipelago contains multiple geographic island groups")
	var land = 0
	var owners = PackedInt32Array()
	owners.resize(size * size)
	owners.fill(-1)
	for group in geography.island_groups:
		var start = Vector2i(group.start[0], group.start[1])
		check(world.is_walkable(start), "island group start is on usable, unobstructed land")
		check(geography.islands[group.main_island].cells >= 96, "each main island has a contiguous usable interior")
		for y in range(-2, 3):
			for x in range(-2, 3):
				check(world.get_cell(start.x + x, start.y + y, 0) == WorldTypes.Tile.LAND and world.is_clear(start.x + x, start.y + y), "each island group reserves settlement space")
		var bounds = Rect2i(group.bounds[0], group.bounds[1], group.bounds[2], group.bounds[3])
		for y in range(bounds.position.y, bounds.end.y):
			for x in range(bounds.position.x, bounds.end.x):
				if world.get_cell(x, y, 0) != WorldTypes.Tile.WATER:
					check(owners[y * size + x] < 0, "island groups never overlap")
					owners[y * size + x] = int(group.id)
	var margin = TerrainGenerationProfile.new().ocean_margin(size)
	for y in range(size):
		for x in range(size):
			if world.get_cell(x, y, 0) != WorldTypes.Tile.WATER:
				land += 1
				check(owners[y * size + x] >= 0, "every island belongs to the saved geography")
				check(x >= margin and y >= margin and x < size - margin and y < size - margin, "land never touches the outside ocean margin")
	var reported_land = 0
	for island in geography.islands:
		reported_land += int(island.cells)
	check(land == reported_land, "island areas match the materialized terrain")
	check(land > size * size * 0.005 and land < size * size * 0.5, "substantial islands leave a predominantly open ocean")
	_check_channels(world, owners)
	for span in generator.report.paths.bridges:
		check(owners[span.start.y * size + span.start.x] == owners[span.end.y * size + span.end.x], "generated bridges stay within a single island_group")
	check(generator.report.rivers == 0 and (generator.report.ponds > 0 or size < 1024), "pools enrich islands without river cuts through island_groups")
	print("OCEAN_SAMPLE: ", JSON.stringify({"size": size, "seed": seed_value, "elapsed_ms": Time.get_ticks_msec() - started,
		"archipelagos": geography.archipelagos.size(), "island_groups": geography.island_groups.size(), "islands": geography.islands.size(), "land_cells": land,
		"ruins": generator.report.ruins.size(), "farms": generator.report.farms.sites.size(), "timings_ms": generator.report.timings_ms}))
	return world

func _check_channels(world: WorldData, owners: PackedInt32Array) -> void:
	# Independent multi-source expansion measures shortest bank-to-bank water
	# distances, catching accidental land bridges and chains through satellites.
	var distance = PackedByteArray()
	distance.resize(owners.size())
	distance.fill(255)
	var queue = PackedInt32Array()
	for cell in range(owners.size()):
		if owners[cell] >= 0:
			distance[cell] = 0
			queue.append(cell)
	var head = 0
	var separated = true
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] > BridgeCrossings.MAX_WATER_CELLS:
			continue
		var point = Vector2i(cell % world.map_size, cell / world.map_size)
		for step in TerrainGenerationContext.NEIGHBORS:
			var next = point + step
			if not world.contains(next):
				continue
			var index = next.y * world.map_size + next.x
			if distance[index] == 255:
				distance[index] = distance[cell] + 1
				owners[index] = owners[cell]
				queue.append(index)
			elif owners[index] != owners[cell] and distance[index] + distance[cell] <= BridgeCrossings.MAX_WATER_CELLS:
				separated = false
	check(separated, "distinct island_groups have no bridgeable water crossing, including via satellite chains")

func _check_persistence(world: WorldData) -> void:
	var document = SaveService.encode(world)
	var restored = SaveService.decode(JSON.parse_string(JSON.stringify(document)))
	check(restored.error == OK and restored.world.snapshot() == world.snapshot(), "ocean cells and complete hierarchy survive a JSON round trip")
	var directory = "user://ocean-test-" + str(OS.get_process_id())
	check(SaveService.save_game(directory, world, {}, 23) == OK, "SQLite commits ocean geography with the terrain")
	var loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.tick == 23 and loaded.world.snapshot() == world.snapshot(), "SQLite restores all geography and cells without regeneration")
	ModFixture.remove_tree(directory)

func _check_untrusted(world: WorldData) -> void:
	var original = SaveService.encode(world)
	for field in ["ocean_density", "geography"]:
		var missing = original.duplicate(true)
		if field == "ocean_density":
			missing.world.generation.profile.erase(field)
		else:
			missing.world.generation.erase(field)
		check(SaveService.decode(missing).error != OK, "current ocean metadata requires " + field)
	for invalid in [-1.0, 2.1, NAN, "ocean"]:
		var document = original.duplicate(true)
		document.world.generation.profile.ocean_density = invalid
		check(SaveService.decode(document).error != OK, "invalid ocean settings rejected")
	var bad = original.duplicate(true)
	bad.world.generation.geography.island_groups[0].main_island = 999999
	check(SaveService.decode(bad).error != OK, "invalid island reference rejected")
	bad = original.duplicate(true)
	bad.world.generation.geography.archipelagos[0].island_groups.append(0)
	check(SaveService.decode(bad).error != OK, "duplicate island group membership rejected")
	bad = original.duplicate(true)
	bad.world.generation.geography.islands[0].bounds[0] = world.map_size
	check(SaveService.decode(bad).error != OK, "out-of-bounds geography rejected")

func _terrain(world: WorldData) -> Array:
	return world.snapshot().chunks.map(func(chunk): return chunk.terrain)

func _check_layout_scale() -> void:
	for seed_value in range(32):
		var profile = TerrainGenerationProfile.new()
		var plan = OceanLayoutPlan.create(4096, seed_value, profile)
		check(plan.archipelagos.size() >= 3, "large ocean has several distant archipelagos")
		for arch in plan.archipelagos:
			check(arch.island_groups.size() >= 2, "each archipelago contains several major landforms")
			for other in plan.archipelagos:
				if arch.id >= other.id:
					continue
				check(Vector2(arch.center).distance_to(Vector2(other.center)) - arch.radius - other.radius >= plan.ocean_passage - 2, "archipelagos have at least a wide open ocean passage")
		for group in plan.island_groups:
			check(Rect2i(0, 0, 4096, 4096).encloses(group.bounds), "complete geographic recipes fit the world")
			for other in plan.island_groups:
				if group.id >= other.id or group.archipelago != other.archipelago:
					continue
				var required = maxf(OceanLayoutPass.ISLAND_GROUP_GAP, plan.archipelagos[group.archipelago].radius * 0.22)
				check(Vector2(group.center).distance_to(Vector2(other.center)) - group.radius - other.radius >= required - 2, "major islands within an archipelago have meaningful sea crossings")
