extends SceneTree

const SEEDS = [1, 42, 12345, 7777, 934095, 8675309]
var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SOIL: " + message)

func _run() -> void:
	_check_banks()
	_check_climates()
	_check_islands()
	print("SOIL_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _fixture(seed_value: int, density: float = 1.0) -> Dictionary:
	var profile = TerrainGenerationProfile.new()
	profile.mud_density = density
	var world = WorldData.new(192, seed_value)
	world.notifications_enabled = false
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, profile)
	var pool = Rect2i(72, 56, 24, 24)
	var bay = Rect2i(16, 120, 48, 16)
	for y in range(16, 176):
		for x in range(16, 176):
			if pool.has_point(Vector2i(x, y)) or bay.has_point(Vector2i(x, y)):
				continue
			context.land[y * context.size + x] = 1
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	context.find_islands()
	# Explicitly exercise ordinary ground, independently of the rare climate roll.
	context.habitat().marsh_islands.fill(0)
	return {"world": world, "context": context}

func _check_banks() -> void:
	var counts = {"pool_cells": 0, "pool_mud": 0, "coast_cells": 0, "coast_mud": 0,
		"bay_cells": 0, "bay_mud": 0, "inland_mud": 0}
	for seed_value in SEEDS:
		var fixture = _fixture(seed_value)
		var world: WorldData = fixture.world
		var context: TerrainGenerationContext = fixture.context
		var habitat = context.habitat()
		check(habitat.pool_distance[56 * 192 + 71] == 0 and habitat.coast_distance[56 * 192 + 71] == 255,
			"enclosed freshwater banks have independent wet-ground influence")
		check(habitat.pool_distance[32 * 192 + 16] == 255, "open ocean does not seed freshwater banks")
		SoilPass.new().generate(TerrainGenerationRun.new(world, context))
		for y in range(1, context.size - 1):
			for x in range(1, context.size - 1):
				var cell = y * context.size + x
				if context.land[cell] == 0:
					check(world.get_cell(x, y, 0) == WorldTypes.Tile.WATER, "soil never fills water")
					continue
				var mud = int(world.get_cell(x, y, 0) == WorldTypes.Tile.MUD)
				if context.reserved(Vector2i(x, y), 4):
					check(mud == 0, "the starting clearing keeps its grass buffer")
				if habitat.pool_distance[cell] <= 2:
					counts.pool_cells += 1
					counts.pool_mud += mud
				if x <= 18 and y >= 24 and y < 100:
					counts.coast_cells += 1
					counts.coast_mud += mud
				if Rect2i(48, 116, 20, 24).has_point(Vector2i(x, y)) and habitat.coast_distance[cell] <= 2:
					counts.bay_cells += 1
					counts.bay_mud += mud
				if habitat.water_distance[cell] >= 8:
					counts.inland_mud += mud
				if mud != 0:
					var connected = false
					for step in TerrainGenerationContext.NEIGHBORS:
						connected = connected or world.get_cell(x + step.x, y + step.y, 0) == WorldTypes.Tile.MUD
					check(connected, "soil forms connected patches without isolated brown pixels")
	var pool_rate = float(counts.pool_mud) / counts.pool_cells
	var coast_rate = float(counts.coast_mud) / counts.coast_cells
	var bay_rate = float(counts.bay_mud) / counts.bay_cells
	check(pool_rate > 0.15 and pool_rate > coast_rate * 3.0, "pool banks remain muddy while exposed shores stay mostly dry")
	check(coast_rate < 0.08, "ordinary ocean shores do not acquire a broad mud fringe")
	check(bay_rate > coast_rate * 1.5, "recessed bays retain more wet soil than straight exposed coasts")
	check(counts.inland_mud > 0, "wet patches can occur away from the shore")
	print("SOIL_BANKS: ", JSON.stringify(counts), "; pool_rate=", pool_rate, "; coast_rate=", coast_rate, "; bay_rate=", bay_rate)

func _check_climates() -> void:
	var normal = _fixture(42)
	var marsh = _fixture(42)
	marsh.context.habitat().marsh_islands.fill(1)
	var soil = SoilPass.new()
	var dry_count = soil.generate(TerrainGenerationRun.new(normal.world, normal.context)).painted_mud_cells
	var wet_count = soil.generate(TerrainGenerationRun.new(marsh.world, marsh.context)).painted_mud_cells
	check(wet_count > dry_count * 1.5, "rare marsh climate retains substantially more mud")
	var dense = _fixture(42, 2.0)
	check(soil.generate(TerrainGenerationRun.new(dense.world, dense.context)).painted_mud_cells > dry_count, "mud density still increases wet-ground coverage")
	var disabled = _fixture(42, 0.0)
	var original = disabled.world.snapshot()
	check(soil.generate(TerrainGenerationRun.new(disabled.world, disabled.context)).painted_mud_cells == 0 and disabled.world.snapshot() == original,
		"zero mud density preserves the original ground")

func _check_islands() -> void:
	var totals = {"home_land": 0, "home_mud": 0, "small_land": 0, "small_mud": 0}
	var content = ContentCatalog.built_in()
	var profile = TerrainGenerationProfile.new()
	for seed_value in SEEDS:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
		var selected = [arch.islands[0]]
		for radius in [25, 55]:
			var nearest = {}
			var distance = 100000
			for recipe in arch.landforms:
				if recipe.habitable or selected.has(recipe):
					continue
				if absi(recipe.radius - radius) < distance:
					distance = absi(recipe.radius - radius)
					nearest = recipe
			selected.append(nearest)
		for recipe in selected:
			var result = OceanTerrain.generate_island(recipe, seed_value, profile, content, arch)
			check(result.error == OK, "representative complete islands generate")
			if result.error != OK:
				continue
			var mud = 0
			for chunk in result.world.chunks.values():
				mud += chunk.terrain.count(WorldTypes.Tile.MUD)
			check(mud == (result.report.soil.painted_mud_cells - result.report.beaches.replaced_mud_cells), "soil report agrees with ground after beach replacement")
			var ratio = float(mud) / result.report.land_cells
			if result.report.soil.marsh_islands == 0:
				var prefix = "home" if recipe.habitable else "small"
				totals[prefix + "_land"] += result.report.land_cells
				totals[prefix + "_mud"] += mud
				check(ratio < (0.13 if recipe.habitable else 0.22), "ordinary islands remain predominantly grass and beach")
			if seed_value == 12345 and recipe.habitable:
				var no_mud = profile.copy()
				no_mud.mud_density = 0.0
				var bare = OceanTerrain.generate_island(recipe, seed_value, no_mud, content, arch)
				check(result.heights == bare.heights, "soil changes preserve ocean depths and island elevations")
				for coords in result.world.chunks:
					var same = true
					var terrain: PackedInt32Array = result.world.chunks[coords].terrain
					var other: PackedInt32Array = bare.world.chunks[coords].terrain
					for cell in range(terrain.size()):
						same = same and (terrain[cell] == WorldTypes.Tile.WATER) == (other[cell] == WorldTypes.Tile.WATER)
					check(same, "soil settings preserve every land/water cell in each island chunk")
			print("SOIL_ISLAND: seed=", seed_value, "; radius=", recipe.radius, "; home=", recipe.habitable,
				"; marsh=", result.report.soil.marsh_islands, "; land=", result.report.land_cells, "; mud_fraction=", ratio)
	var home_rate = float(totals.home_mud) / totals.home_land
	var small_rate = float(totals.small_mud) / totals.small_land
	# Curved shore contours alter the area of coastal habitats. Keep the sparse
	# mud target broad enough for that geography, while still catching dominance
	# or disappearing soil across the representative islands.
	check(home_rate >= 0.04 and home_rate <= 0.10, "ordinary home-island samples keep 4-10 percent mud by land area")
	check(small_rate <= 0.12, "small-island drainage prevents widespread mud dominance")
	print("SOIL_COVERAGE: ", JSON.stringify(totals), "; home_rate=", home_rate, "; small_rate=", small_rate)
