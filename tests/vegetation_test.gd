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
	root.get_node("Settings").save_before_quit = false
	_check_habitat()
	_check_density()
	_check_eligibility()
	print("VEGETATION_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _fixture(seed_value: int, ecology: int, ground: int) -> Dictionary:
	var profile = TerrainGenerationProfile.new()
	profile.vegetation_ecology = ecology
	profile.tree_density = 0.5
	profile.bush_density = 0.12
	profile.forest_scale = 24
	var world = WorldData.new(192, seed_value)
	world.notifications_enabled = false
	var context = TerrainGenerationContext.new(world, profile)
	context.clearing_radius = 0
	for y in range(8, 184):
		for x in range(8, 184):
			if Rect2i(64, 64, 64, 64).has_point(Vector2i(x, y)):
				continue
			context.land[y * context.size + x] = 1
			world.set_cell(x, y, 0, ground)
	return {"world": world, "context": context}

func _check_habitat():
	var fixture = _fixture(42, 1, WorldTypes.Tile.LAND)
	var context: TerrainGenerationContext = fixture.context
	var habitat = context.habitat()
	check(habitat == context.habitat(), "soil and vegetation reuse one worker-owned habitat")
	check(habitat.water_distance[64 * 192 + 63] == 0 and habitat.coast_distance[64 * 192 + 63] == 255,
		"enclosed pool banks are wet without being treated as exposed ocean")
	check(habitat.water_distance[32 * 192 + 8] == 0 and habitat.coast_distance[32 * 192 + 8] == 0,
		"open coast is recognized independently of enclosed water")
	var old = _fixture(42, 0, WorldTypes.Tile.LAND)
	var soil = SoilPass.new()
	check(soil.generate(fixture.world, context) == soil.generate(old.world, old.context), "shared moisture preserves the old soil count")
	check(fixture.world.snapshot().chunks == old.world.snapshot().chunks, "vegetation upgrade does not repaint soil or coastline")
	# A landscape revision connecting the pool to the sea invalidates both
	# caches. A reused generation context must not keep freshwater conditions.
	for x in range(8, 65):
		context.land[90 * context.size + x] = 0
	context.find_islands()
	check(context.habitat() != habitat and context.habitat().coast_distance[64 * 192 + 63] == 0,
		"revised land masks invalidate cached habitat and ocean connectivity")
	var tiny = WorldData.new(16, 1)
	var tiny_context = TerrainGenerationContext.new(tiny, TerrainGenerationProfile.new())
	tiny_context.land[8 * 16 + 8] = 1
	check(tiny_context.habitat().water_distance[8 * 16 + 8] == 0, "small isolated land features stay within habitat bounds")

func _check_density():
	var counts = {"mud_trees": 0, "old_mud_trees": 0, "grass_trees": 0, "coast_cells": 0, "coast_plants": 0,
		"pool_cells": 0, "pool_plants": 0, "old_coast_plants": 0, "mud_bushes": 0, "old_mud_bushes": 0}
	for seed_value in SEEDS:
		var wet = _fixture(seed_value, 1, WorldTypes.Tile.MUD)
		var original = _fixture(seed_value, 0, WorldTypes.Tile.MUD)
		var grass = _fixture(seed_value, 1, WorldTypes.Tile.LAND)
		var pass_instance = VegetationPass.new()
		var wet_report = pass_instance.generate(wet.world, wet.context)
		var old_report = pass_instance.generate(original.world, original.context)
		var grass_report = pass_instance.generate(grass.world, grass.context)
		counts.mud_trees += wet_report.trees + wet_report.dead_trees
		counts.old_mud_trees += old_report.trees + old_report.dead_trees
		counts.grass_trees += grass_report.trees + grass_report.dead_trees
		counts.mud_bushes += wet_report.bushes
		counts.old_mud_bushes += old_report.bushes
		var habitat: TerrainHabitat = wet.context.habitat()
		var edge_trees = 0
		for cell in range(wet.context.land.size()):
			if wet.context.land[cell] == 0:
				continue
			var x = cell % wet.context.size
			var y = cell / wet.context.size
			var tile = wet.world.get_cell(x, y, WorldTypes.Layer.PLANT)
			if habitat.water_distance[cell] <= 1:
				edge_trees += int(tile in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE])
			if habitat.coast_distance[cell] <= 5:
				counts.coast_cells += 1
				counts.coast_plants += int(tile >= 0)
				counts.old_coast_plants += int(original.world.get_cell(x, y, WorldTypes.Layer.PLANT) >= 0)
			elif habitat.coast_distance[cell] == 255 and habitat.water_distance[cell] >= 2 and habitat.water_distance[cell] <= 5:
				counts.pool_cells += 1
				counts.pool_plants += int(tile >= 0)
		check(edge_trees == 0, "ordinary trees avoid saturated mud at the waterline")
		var repeat = _fixture(seed_value, 1, WorldTypes.Tile.MUD)
		pass_instance.generate(repeat.world, repeat.context)
		check(repeat.world.snapshot().chunks == wet.world.snapshot().chunks, "habitat-driven vegetation is deterministic across runs")
	check(counts.mud_trees > 100 and counts.mud_trees < counts.old_mud_trees * 0.5, "wet mud keeps scattered woodland with substantially fewer trees")
	check(counts.grass_trees > counts.mud_trees * 1.8, "firm grassland supports more woodland than muddy ground")
	check(counts.mud_bushes < counts.old_mud_bushes, "mud no longer receives ordinary grassland bush density")
	var coast_rate = float(counts.coast_plants) / counts.coast_cells
	var pool_rate = float(counts.pool_plants) / counts.pool_cells
	check(coast_rate < 0.04 and counts.coast_plants < counts.old_coast_plants * 0.3, "coastal mud remains predominantly open")
	check(pool_rate > coast_rate * 1.5, "sheltered freshwater banks support fuller growth than exposed coastal mud")
	print("VEGETATION_DENSITY: ", JSON.stringify(counts), "; coast_rate=", coast_rate, "; pool_rate=", pool_rate)

func _check_eligibility():
	var fixture = _fixture(12345, 1, WorldTypes.Tile.LAND)
	var world: WorldData = fixture.world
	var context: TerrainGenerationContext = fixture.context
	context.starting_clearings = [{"center": Vector2i(144, 144), "radius": 12}]
	context.cultivated.resize(context.land.size())
	for y in range(24, 40):
		for x in range(24, 88):
			if x < 40:
				world.set_cell(x, y, 0, WorldTypes.Tile.WET_SAND)
			elif x < 56:
				context.cultivated[y * context.size + x] = 1
			elif x < 72:
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
			else:
				world.set_cell(x, y, WorldTypes.Layer.WALL, WorldTypes.Tile.BLACK_WALL)
	VegetationPass.new().generate(world, context)
	var forbidden = 0
	for y in range(context.size):
		for x in range(context.size):
			if world.get_cell(x, y, WorldTypes.Layer.PLANT) < 0:
				continue
			if not context.is_land(x, y) or context.reserved(Vector2i(x, y)) or Rect2i(24, 24, 64, 16).has_point(Vector2i(x, y)):
				forbidden += 1
	check(forbidden == 0, "water, wet sand, crops, structures and starting clearings remain free of wild vegetation")
	fixture = _fixture(42, 1, WorldTypes.Tile.LAND)
	fixture.context.profile.tree_density = 0.0
	fixture.context.profile.bush_density = 0.0
	check(VegetationPass.new().generate(fixture.world, fixture.context) == {"trees": 0, "dead_trees": 0, "bushes": 0}, "density settings can disable all wild vegetation")
