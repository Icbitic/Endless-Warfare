extends SceneTree

var failures = 0
const SEEDS = [1, 42, 12345, 7777, 934095, 8675309]

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("VEGETATION: " + message)

func _run():
	_check_habitat()
	_check_density(1.0)
	_check_density(TerrainGenerationProfile.DEFAULTS.tree_spacing)
	_check_eligibility()
	_check_spacing()
	_check_regional_candidates()
	_check_wrapped_crowns()
	print("VEGETATION_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _check_regional_candidates() -> void:
	var fixture = _fixture(42,WorldTypes.Tile.LAND)
	fixture.world.climate_enabled = true
	fixture.world.climate_seed = 42
	fixture.world.climate_offset = WorldGeography.cell_at(0.0,8.0)
	fixture.context.climate = WorldClimate.normals(Vector2(fixture.world.climate_offset),42)
	fixture.context.profile.tree_density = 0.2
	fixture.context.profile.bush_density = 0.0
	fixture.context.profile.tree_spacing = 1.0
	var pass_instance = VegetationPass.new()
	pass_instance.generate(TerrainGenerationRun.new(fixture.world,fixture.context))
	var retained = 0
	var old_cutoff = 0.2*1.12
	for pos in _trees(fixture.world):
		var cell: int = pos.y*fixture.context.size+pos.x
		if _candidate_roll(cell,fixture.context.stage_seed(43)) >= old_cutoff:
			retained += 1
	check(retained > 0,"regional forest cores retain valid proposals above the old temperate-only cutoff")

func _candidate_roll(cell: int, seed_value: int) -> float:
	# Independent reference for the native proposal cutoff.
	var value = (cell ^ seed_value) & 0xffffffff
	for i in range(2):
		value = (((value >> 16) ^ value) * 0x45d9f3b) & 0xffffffff
	return (((value >> 16) ^ value) & 0xffffff) / 16777216.0

func _check_wrapped_crowns() -> void:
	# Cross a biogeographic boundary and the longitude seam at the same
	# time. Compare the actual visible species against the spacing reserve.
	for latitude in [-15.0, 15.0]:
		var center = WorldGeography.cell_at(-180, latitude)
		var expected = []
		for live in [false, true]:
			var fixture = _fixture(42, WorldTypes.Tile.LAND)
			var world: WorldData = fixture.world
			world.climate_enabled = true
			world.climate_seed = 42
			world.climate_offset = center - Vector2i(96,96)
			world.notifications_enabled = live
			fixture.context.climate = WorldClimate.normals(Vector2(center),42)
			var report = VegetationPass.new().generate(TerrainGenerationRun.new(world, fixture.context))
			var contents = [report, world.revision]
			for chunk: WorldChunkData in world.chunks.values():
				contents.append([chunk.revision, chunk.objects.keys(), chunk.objects.values()])
			if live:
				check(contents == expected, "bulk and live planting preserve object order and revisions")
				continue
			expected = contents
			var mature = {}
			for pos in _trees(world):
				if world.get_cell(pos.x,pos.y,WorldTypes.Layer.PLANT) != WorldTypes.Tile.TREE: continue
				if WorldClimate.tree_species(world,pos) == "tropical": mature[pos] = true
			check(mature.size() >= 8, "test island exercises mature tropical crowns")
			for pos in mature:
				check(not _near_tree(pos, mature, VegetationPass.EMERGENT_SPACING), "crown spacing respects both hemispheres and wrapped longitude")

func _fixture(seed_value: int, ground: int) -> Dictionary:
	var profile = TerrainGenerationProfile.new()
	profile.tree_density = 0.5
	profile.bush_density = 0.12
	profile.forest_scale = 24
	var world = WorldData.new(192, seed_value)
	world.notifications_enabled = false
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, profile)
	context.clearing_radius = 0
	for y in range(8, 184):
		for x in range(8, 184):
			if Rect2i(64, 64, 64, 64).has_point(Vector2i(x, y)):
				continue
			context.land[y * context.size + x] = 1
			world.set_cell(x, y, 0, ground)
	return {"world": world, "context": context}

func _check_habitat():
	var fixture = _fixture(42, WorldTypes.Tile.LAND)
	var context: TerrainGenerationContext = fixture.context
	var habitat = context.habitat()
	check(habitat == context.habitat(), "soil and vegetation reuse one worker-owned habitat")
	check(habitat.water_distance[64 * 192 + 63] == 0 and habitat.coast_distance[64 * 192 + 63] == 255,
		"enclosed pool banks are wet without being treated as exposed ocean")
	check(habitat.water_distance[32 * 192 + 8] == 0 and habitat.coast_distance[32 * 192 + 8] == 0,
		"open coast is recognized independently of enclosed water")
	var repeat = _fixture(42, WorldTypes.Tile.LAND)
	var soil = SoilPass.new()
	check(soil.generate(TerrainGenerationRun.new(fixture.world, context)) == soil.generate(TerrainGenerationRun.new(repeat.world, repeat.context)), "shared moisture repeats the soil count")
	check(fixture.world.snapshot().chunks == repeat.world.snapshot().chunks, "soil and coastline repeat for the same seed")
	# A landscape revision connecting the pool to the sea invalidates both
	# caches. A reused generation context must not keep freshwater conditions.
	for x in range(8, 65):
		context.land[90 * context.size + x] = 0
	context.find_islands()
	check(context.habitat() != habitat and context.habitat().coast_distance[64 * 192 + 63] == 0,
		"revised land masks invalidate cached habitat and ocean connectivity")
	var tiny = WorldData.new(16, 1)
	var tiny_context = TerrainGenerationContext.new(tiny.map_size, tiny.world_seed, TerrainGenerationProfile.new())
	tiny_context.land[8 * 16 + 8] = 1
	check(tiny_context.habitat().water_distance[8 * 16 + 8] == 0, "small isolated land features stay within habitat bounds")

func _check_density(spacing: float):
	var counts = {"mud_trees": 0, "grass_trees": 0, "coast_cells": 0, "coast_plants": 0,
		"pool_cells": 0, "pool_plants": 0, "mud_bushes": 0, "grass_bushes": 0}
	for seed_value in SEEDS:
		var wet = _fixture(seed_value, WorldTypes.Tile.MUD)
		var grass = _fixture(seed_value, WorldTypes.Tile.LAND)
		wet.context.profile.tree_spacing = spacing
		grass.context.profile.tree_spacing = spacing
		var pass_instance = VegetationPass.new()
		var wet_report = pass_instance.generate(TerrainGenerationRun.new(wet.world, wet.context))
		var grass_report = pass_instance.generate(TerrainGenerationRun.new(grass.world, grass.context))
		counts.mud_trees += wet_report.trees + wet_report.dead_trees
		counts.grass_trees += grass_report.trees + grass_report.dead_trees
		counts.mud_bushes += wet_report.bushes
		counts.grass_bushes += grass_report.bushes
		var habitat: TerrainHabitat = wet.context.habitat()
		var edge_trees = 0
		for cell in range(wet.context.land.size()):
			if wet.context.land[cell] == 0:
				continue
			var x = cell % wet.context.size
			var y = cell / wet.context.size
			var tile = wet.world.get_cell(x, y, WorldTypes.Layer.PLANT)
			# Independent geometric check against the fixture's rectangular ocean
			# and pool, including diagonal corners. Count dry and muddy trees.
			var shore_distance = mini(mini(x - 7, 184 - x), mini(y - 7, 184 - y))
			var pool_distance = Vector2(x, y).distance_to(Vector2(clampi(x, 64, 127), clampi(y, 64, 127)))
			if minf(float(shore_distance), pool_distance) <= 4.0:
				edge_trees += int(tile in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE])
				edge_trees += int(grass.world.get_cell(x, y, WorldTypes.Layer.PLANT) in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE])
			if habitat.coast_distance[cell] <= 5:
				counts.coast_cells += 1
				counts.coast_plants += int(tile >= 0)
			elif habitat.coast_distance[cell] == 255 and habitat.water_distance[cell] >= 2 and habitat.water_distance[cell] <= 5:
				counts.pool_cells += 1
				counts.pool_plants += int(tile >= 0)
		check(edge_trees == 0, "live and dead trees keep a four-cell water setback on dry and muddy ground")
		var repeat = _fixture(seed_value, WorldTypes.Tile.MUD)
		repeat.context.profile.tree_spacing = spacing
		pass_instance.generate(TerrainGenerationRun.new(repeat.world, repeat.context))
		check(repeat.world.snapshot().chunks == wet.world.snapshot().chunks, "habitat-driven vegetation is deterministic across runs")
	check(counts.mud_trees > 100, "wet mud keeps scattered woodland")
	check(counts.mud_bushes < counts.grass_bushes * 0.95, "mud has fewer ordinary bushes than grassland")
	# Stand area and seedling density both respond to ground suitability, so
	# competition must not erase the difference between dry and muddy woodland.
	var habitat_ratio = 1.5
	check(counts.grass_trees > counts.mud_trees * habitat_ratio, "firm grassland supports more woodland than muddy ground")
	var coast_rate = float(counts.coast_plants) / counts.coast_cells
	check(coast_rate < 0.04, "coastal mud remains predominantly open")
	var pool_rate = float(counts.pool_plants) / counts.pool_cells
	check(pool_rate > coast_rate * 1.5, "sheltered freshwater banks support fuller growth than exposed coastal mud")
	print("VEGETATION_DENSITY: spacing=", spacing, "; ", JSON.stringify(counts), "; coast_rate=", coast_rate, "; pool_rate=", pool_rate)

func _trees(world: WorldData) -> Dictionary:
	var result = {}
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			var tile: int = world.chunks[coords].objects[local]
			if tile in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE]:
				result[coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)] = tile
	return result

func _near_tree(pos: Vector2i, trees: Dictionary, spacing: float) -> bool:
	var reach = ceili(spacing)
	for y in range(pos.y - reach, pos.y + reach + 1):
		for x in range(pos.x - reach, pos.x + reach + 1):
			var other = Vector2i(x, y)
			if other != pos and pos.distance_squared_to(other) < spacing * spacing and trees.has(other):
				return true
	return false

func _check_spacing() -> void:
	var checked = 0
	var suppressed = 0
	for seed_value in [42, 12345, 99]:
		var baseline = _fixture(seed_value, WorldTypes.Tile.LAND)
		baseline.context.profile.tree_spacing = 1.0
		var original = VegetationPass.new().generate(TerrainGenerationRun.new(baseline.world, baseline.context))
		var candidates = _trees(baseline.world)
		for spacing in [2.0, 2.5, 4.0]:
			var fixture = _fixture(seed_value, WorldTypes.Tile.LAND)
			fixture.context.profile.tree_spacing = spacing
			var report = VegetationPass.new().generate(TerrainGenerationRun.new(fixture.world, fixture.context))
			var trees = _trees(fixture.world)
			var crowded = 0
			var orphaned = 0
			var invented = 0
			for pos in trees:
				crowded += int(_near_tree(pos, trees, spacing))
				invented += int(candidates.get(pos, -1) != trees[pos])
			for pos in candidates:
				if not trees.has(pos):
					suppressed += 1
					orphaned += int(not _near_tree(pos, trees, spacing))
			check(crowded == 0, "accepted trunk spacing also holds across chunk boundaries")
			check(invented == 0, "spacing preserves eligible roots and the live/dead choice")
			check(orphaned == 0, "only an accepted trunk can suppress an eligible neighbour")
			check(trees.size() == report.trees + report.dead_trees and report.bushes == original.bushes,
				"generation reports count accepted trees and retain the independent bush population")
			checked += trees.size()
	# Existing authored or earlier-stage trees are retained, even if close to
	# each other; new roots must respect both, including the chunk seam.
	var fixed = {Vector2i(31, 40): WorldTypes.Tile.TREE, Vector2i(32, 40): WorldTypes.Tile.DEAD_TREE}
	var planted = _fixture(42, WorldTypes.Tile.LAND)
	planted.context.profile.tree_spacing = 4.0
	for pos in fixed:
		planted.world.set_cell(pos.x, pos.y, WorldTypes.Layer.PLANT, fixed[pos])
	var report = VegetationPass.new().generate(TerrainGenerationRun.new(planted.world, planted.context))
	var trees = _trees(planted.world)
	var conflicts = 0
	for pos in trees:
		if not fixed.has(pos):
			conflicts += int(_near_tree(pos, fixed, 4.0))
	for pos in fixed:
		check(trees.get(pos) == fixed[pos], "pre-existing trunks remain intact")
	check(conflicts == 0 and trees.size() == report.trees + report.dead_trees + fixed.size(),
		"pre-existing trunks reserve spacing without being counted as new vegetation")
	check(checked > 1000 and suppressed > 100, "spacing fixtures exercise dense and sparse accepted populations")
	print("VEGETATION_SPACING: accepted=", checked, "; suppressed=", suppressed, "; fixtures=9")

func _check_eligibility():
	var fixture = _fixture(12345, WorldTypes.Tile.LAND)
	var world: WorldData = fixture.world
	var context: TerrainGenerationContext = fixture.context
	context.center = Vector2i(144, 144)
	context.clearing_radius = 12
	for y in range(24, 40):
		for x in range(24, 88):
			if x < 40:
				continue
			elif x < 56:
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
			elif x < 72:
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
			else:
				world.set_cell(x, y, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
	for y in range(24, 40):
		for x in range(8, 11):
			world.set_cell(x, y, 0, WorldTypes.Tile.SAND)
	VegetationPass.new().generate(TerrainGenerationRun.new(world, context))
	var forbidden = 0
	for y in range(context.size):
		for x in range(context.size):
			if world.get_cell(x, y, WorldTypes.Layer.PLANT) < 0:
				continue
			if not context.is_land(x, y) or context.reserved(Vector2i(x, y)) or Rect2i(40, 24, 48, 16).has_point(Vector2i(x, y)) or Rect2i(8, 24, 3, 16).has_point(Vector2i(x, y)):
				forbidden += 1
	check(forbidden == 0, "water, lower beaches, crops, structures and starting clearings remain free of wild vegetation")
	fixture = _fixture(42, WorldTypes.Tile.LAND)
	fixture.context.profile.tree_density = 0.0
	fixture.context.profile.bush_density = 0.0
	check(VegetationPass.new().generate(TerrainGenerationRun.new(fixture.world, fixture.context)) == {"trees": 0, "dead_trees": 0, "bushes": 0}, "density settings can disable all wild vegetation")
