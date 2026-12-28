extends SceneTree

var failures = 0
const Market = preload("res://core/generation/market_streets.gd")
const STEPS = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("GENERATION: " + message)

func _run():
	_check_regional_sites()
	_check_ruin_layouts()
	_check_road_surface()
	_check_road_networks()
	_check_basins()
	var first: WorldData = IslandFixture.create(42).world
	var second: WorldData = IslandFixture.create(42).world
	check(first.snapshot() == second.snapshot(), "production islands, ruins and vegetation repeat for the same seed")
	var profile = TerrainGenerationProfile.new()
	profile.tree_density = 0.0
	profile.bush_density = 0.0
	profile.ruin_density = 0.0
	var bare: WorldData = IslandFixture.create(42, profile).world
	check(_terrain(first) == _terrain(bare), "decoration settings preserve coastline and pools")
	profile.mud_density = 0.0
	profile.beach_density = 0.0
	var grass_only = IslandFixture.create(42, profile)
	check(grass_only.report.soil.painted_mud_cells == 0, "natural mud can be disabled")
	for y in range(first.map_size):
		for x in range(first.map_size):
			check((first.get_cell(x, y, 0) == WorldTypes.Tile.WATER) == (grass_only.world.get_cell(x, y, 0) == WorldTypes.Tile.WATER), "soil preserves land/water geography")
	for chunk in bare.chunks.values():
		check(chunk.objects.is_empty(), "disabled decorations leave no objects")
	check(TerrainGenerationProfile.valid_metadata(first.generation_info, first.map_size), "current island metadata validates")
	for key in ["max_ruins", "mud_density", "beach_density", "tree_spacing"]:
		var invalid = first.generation_info.duplicate(true)
		invalid.profile[key] = -1.0
		check(not TerrainGenerationProfile.valid_metadata(invalid, first.map_size), "invalid profile setting rejected: " + key)
	for spacing in [0.99, 8.01, INF, NAN]:
		var invalid = profile.snapshot()
		invalid.tree_spacing = spacing
		check(TerrainGenerationProfile.from_dictionary(invalid) == null, "invalid trunk spacing is rejected")
	profile.tree_spacing = 2.5
	var missing = profile.snapshot()
	missing.erase("rainforest_density")
	check(TerrainGenerationProfile.from_dictionary(missing) == null, "incomplete profiles are rejected")
	var obsolete = profile.snapshot()
	obsolete["settlement_layout"] = 3
	check(TerrainGenerationProfile.from_dictionary(obsolete) == null, "obsolete profiles are never replayed on new coasts")
	check(profile.copy().rainforest_density == 1.0, "new worlds default to dense wet forest")
	for weight in [-0.01, 1.01]:
		var invalid = profile.snapshot()
		invalid.rainforest_density = weight
		check(TerrainGenerationProfile.from_dictionary(invalid) == null, "rainforest density is normalized")
	check(profile.copy().tree_spacing == 2.5, "profile copies retain fractional planting spacing")
	# Pin four distinct production sites with real floors. Most islands now
	# have only a light camp or no buildings.
	for slot in [Vector2i(1,2), Vector2i(18,2), Vector2i(36,2), Vector2i(99,0)]:
		var seed_value = slot.x
		var fixture = IslandFixture.at_index(seed_value,slot.y,45,false)
		var world: WorldData = fixture.world
		var report: Dictionary = fixture.report
		check(report.islands.size() == 1 and report.land_cells > 6500, "a production domain island is one useful connected landmass")
		check(_enclosed_pools(world) >= report.ponds, "pools remain enclosed water bodies")
		_check_road_report(world, report)
		check(not report.has("farms") and not report.timings_ms.has("farms_ms"), "generation has no farm stage")
		_check_start(world)
		_check_sampling_border(world)
		_check_world(world, report)
		print("GENERATION_SAMPLE: seed=", seed_value, "; island=", fixture.recipe.id, "; land=", report.land_cells, "; ruins=", report.ruins.size())
	print("GENERATION_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

# The lake mask is used for pathfinding as well as the visible banks. Check
# the cells added by the pond pass separately from naturally enclosed water.
func _check_basins() -> void:
	var profile := TerrainGenerationProfile.new()
	var arch := ArchipelagoAtlas.archipelago(Vector2i.ZERO, 99, profile)
	var recipe: Dictionary = arch.islands[3]
	var side: int = recipe.bounds.size.x
	var start: Vector2i = recipe.center - recipe.bounds.position
	var wet := IslandGeometry.baseline(recipe, 99, profile, arch)
	var dry_profile := profile.copy()
	dry_profile.pond_density = 0.0
	var dry := IslandGeometry.baseline(recipe, 99, dry_profile, arch)
	check(dry.pond_count == 0 and wet.pond_count > 0, "regional pond density controls the basin pass")
	check(dry.ocean == wet.ocean, "freshwater leaves the ocean and coastal inlets untouched")
	var added := 0
	var land: PackedByteArray = wet.land
	for i in land.size():
		if land[i] or not dry.land[i]: continue
		added += 1
		var p := Vector2i(i % side, i / side)
		check(p.distance_to(start) > wet.clearing_radius + 2 and wet.heights[i] < 0.0,
			"the bed has depth and stays outside the starting clearing")
		var square := false
		for j: int in [i, i - 1, i - side, i - side - 1]:
			if not (land[j] or land[j + 1] or land[j + side] or land[j + side + 1]):
				square = true
				break
		check(square, "new water has room for a full rounded bank at " + str(p))
	check(added == dry.land_cells - wet.land_cells and added > 0, "lakes only remove dry land")
	var repeated = IslandGeometry.baseline(recipe, 99, profile, arch)
	check(repeated.land == wet.land and repeated.heights == wet.heights,
		"changing pond density does not overwrite the configured basin cache")

func _check_regional_sites() -> void:
	var settings = TerrainGenerationProfile.new()
	var content = ContentCatalog.built_in()
	# Pin the island index as well as the seed. Never skip a failed
	# destination by silently looking for the next inhabited island.
	for sample in [[2, 3, 76, ""], [1, 1, 27, "chart_camp"], [1, 10, 45, "cloister"], [10, 3, 45, "bread_market"]]:
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, sample[0], settings)
		var recipe: Dictionary = arch.landforms[sample[1]].duplicate(true)
		recipe.habitat_origin = WorldGeography.cell_at(0, sample[2]) - recipe.bounds.size / 2
		var feature = OceanTerrain.generate_island(recipe, sample[0], settings, content, arch)
		var report: Dictionary = feature.report
		var sites: Array = report.ruins
		if sample[3] == "":
			check(sites.is_empty(), "untouched island has no settlements")
		else:
			check(not sites.is_empty() and sites.front().blueprint == sample[3], "expected site " + sample[3])
		if sample[3] in ["", "chart_camp"]:
			check(sites.size() <= 1 and report.roofs.rooms == 0 and report.paths.cells == 0, "camp or wilderness has no constructed roads or buildings")
			check(not report.discoveries.any(func(stop): return not stop.journey.is_empty()), "no second expedition on an empty island or camp")
			for chunk: WorldChunkData in feature.world.chunks.values():
				for p in chunk.objects:
					check(p.z not in [WorldTypes.Layer.PATH, WorldTypes.Layer.FLOOR, WorldTypes.Layer.WALL, WorldTypes.Layer.ROOF], "no structural tile outside settlements")
		elif sample[3] == "cloister":
			check(sites.size() == 1 and not sites[0].get("village", false), "abandoned complex stands alone")
		else:
			check(sites.size() >= 3 and report.roofs.rooms >= 16, "market supports homes and outlying workers")
			check(report.paths.trails == sites.size() - 1, "each district joins the town")
			_check_road_report(feature.world, report)
			_check_world(feature.world, report, true)

func _check_ruin_layouts() -> void:
	# Damage must never be the only entrance: keep walls and floors intact.
	var ruins = RuinsPass.new()
	var blueprints: Array = []
	for variant in range(3):
		blueprints.append_array(RuinBlueprints.small(variant) + RuinBlueprints.large(variant))
	for blueprint in blueprints:
		var dimensions = Vector2i(blueprint.rows[0].length(), blueprint.rows.size())
		var expected_floors = 0
		var expected_walls = 0
		for row in blueprint.rows:
			check(row.length() == dimensions.x, "blueprint rows have a consistent width")
			for x in range(row.length()):
				check(row[x] in [" ", ".", "+", "#", "=", ":"], "blueprints only use supported markers")
				expected_floors += int(row[x] in [".", "+"])
				expected_walls += int(row[x] == "#")
		var pristine: Dictionary = blueprint.duplicate(true)
		pristine.wall_decay = [0.0, 0.0]
		pristine.floor_loss = 0.0
		for rotation in range(4):
			var world = WorldData.new(96, 42)
			world.notifications_enabled = false
			for y in range(3):
				for x in range(3):
					var chunk = WorldChunkData.new()
					chunk.terrain.fill(WorldTypes.Tile.LAND)
					world.chunks[Vector2i(x, y)] = chunk
			var size = Vector2i(dimensions.y, dimensions.x) if rotation % 2 == 1 else dimensions
			var bounds = Rect2i(Vector2i(8, 8), size)
			var rng = RandomNumberGenerator.new()
			rng.seed = 42
			ruins._stamp(world, pristine, bounds, rotation, rng)
			var walkable = PackedByteArray()
			walkable.resize(world.map_size * world.map_size)
			for y in range(world.map_size):
				for x in range(world.map_size):
					walkable[y * world.map_size + x] = int(world.is_walkable(Vector2i(x, y)))
			var reached = _reachable(walkable, world.map_size)
			var floors = 0
			var walls = 0
			var accessible = true
			var contained = true
			for coords in world.chunks:
				for local in world.chunks[coords].objects:
					var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
					contained = contained and bounds.has_point(pos)
					if local.z == WorldTypes.Layer.FLOOR:
						floors += 1
						accessible = accessible and reached[pos.y * world.map_size + pos.x] != 0
					elif local.z == WorldTypes.Layer.WALL:
						walls += 1
			check(floors == expected_floors and walls == expected_walls, "pristine layout keeps every room and wall")
			check(contained, "%s rotation %d stays inside its footprint" % [blueprint.id, rotation])
			check(accessible, "%s rotation %d has accessible rooms without collapsed walls" % [blueprint.id, rotation])
		var rng = RandomNumberGenerator.new()
		rng.seed = 99
		var damage = ruins._damage(blueprint.rows, 0.18, 0.06, rng)
		check(not damage.walls.is_empty(), "weathering produces collapsed wall sections")
		for pos in damage.walls:
			check(STEPS.any(func(step): return damage.walls.has(pos + step)), "collapsed masonry forms connected sections rather than isolated missing tiles")
		for pos in damage.floors:
			check(blueprint.rows[pos.y][pos.x] != "+", "damage preserves deliberate doors")

func _terrain(world: WorldData) -> PackedByteArray:
	var result = PackedByteArray()
	result.resize(world.map_size * world.map_size)
	for y in range(world.map_size):
		for x in range(world.map_size):
			result[y * world.map_size + x] = world.get_cell(x, y, 0)
	return result

func _road_fixture(exits: Array, water: Array[Rect2i] = []) -> Dictionary:
	var world = WorldData.new(192, 42)
	world.notifications_enabled = false
	for y in range(6):
		for x in range(6):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, TerrainGenerationProfile.new())
	context.land.fill(1)
	for area in water:
		for y in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				world.set_cell(x, y, 0, WorldTypes.Tile.WATER)
				context.land[y * context.size + x] = 0
	context.find_islands()
	for index in range(exits.size()):
		var gate: Dictionary = exits[index].duplicate()
		gate.site = index
		gate.tile = WorldTypes.Tile.DIRT_ROAD
		var bounds = Rect2i(gate.position - Vector2i.ONE * 2 - gate.direction * 2, Vector2i.ONE * 5)
		context.ruins.append({"blueprint": "fixture", "bounds": bounds, "rotation": 0, "island": context.island_at(gate.position)})
		context.ruin_path_exits.append(gate)
		world.set_cell(gate.position.x, gate.position.y, 1, gate.tile)
		var doorstep: Vector2i = gate.position - gate.direction
		world.set_cell(doorstep.x, doorstep.y, 1, gate.tile)
	return {"world": world, "context": context}

func _check_road_surface() -> void:
	# When a curve crosses both axes at once, earlier maps step sideways first.
	var diagonal = TrailCurve.cubic(Vector2.ZERO, Vector2.ZERO, Vector2(3, 3), Vector2(3, 3))
	check(diagonal == [Vector2i.ZERO, Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 1),
		Vector2i(2, 2), Vector2i(3, 2), Vector2i(3, 3)], "cardinal curve keeps the original tie break")
	var fixture = _road_fixture([], [Rect2i(32, 30, 1, 1)])
	var world: WorldData = fixture.world
	var context: TerrainGenerationContext = fixture.context
	world.set_cell(30, 29, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
	var planner = RoadRoutePlanner.new(world, context)
	var bank = Vector2i(31, 30)
	check(not planner._passable(bank) and planner._passable(bank, true), "only an entrance can use the pond rim across a chunk boundary")
	check(not planner._passable(Vector2i(32, 30), true) and not planner._passable(context.center, true),
		"an entrance cannot override water or the starting area")
	var gate = Vector2i(30, 30)
	check(planner._passable(gate), "open soil admits a road")
	planner.reserve(Rect2i(gate, Vector2i.ONE))
	var grid = AStarGrid2D.new()
	grid.region = Rect2i(27, 25, 11, 10)
	grid.update()
	TerrainKernel.prepare_road_grid(grid, context.size, planner._costs)
	check(grid.is_point_solid(gate) and planner._passable(gate, true), "late reservations keep the gate for its own route")
	check(grid.is_point_solid(bank) and grid.is_point_solid(Vector2i(32, 30)), "search and curved paths avoid the same bank")
	check(grid.get_point_weight_scale(Vector2i(30, 29)) > grid.get_point_weight_scale(Vector2i(29, 29)),
		"the pathfinder still favors dry ground over mud")

func _check_road_networks() -> void:
	var starts = [Vector2i(150, 40), Vector2i(30, 40), Vector2i(40, 150), Vector2i(40, 30)]
	var ends = [Vector2i(30, 60), Vector2i(150, 60), Vector2i(60, 30), Vector2i(60, 150)]
	for index in range(STEPS.size()):
		var direction: Vector2i = STEPS[index]
		var fixture = _road_fixture([{"position": starts[index], "direction": direction}, {"position": ends[index], "direction": -direction}])
		var before = _terrain(fixture.world)
		var counts = RuinPathsPass.new().generate(TerrainGenerationRun.new(fixture.world, fixture.context))
		check(counts.trails == 1 and counts.cells > 36, "distant entrances connect in every orientation instead of arbitrary short extensions")
		check(before == _terrain(fixture.world), "roads never repaint the geography")
		check(fixture.world.has_cell(starts[index].x + direction.x, starts[index].y + direction.y, 1), "a route leaves along its entrance tangent")
		_check_road_report(fixture.world, {"ruins": fixture.context.ruins, "paths": counts})
	var single = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}])
	var untouched = single.world.snapshot()
	var isolated = RuinPathsPass.new().generate(TerrainGenerationRun.new(single.world, single.context))
	check(isolated.trails == 0 and isolated.cells == 0 and single.world.snapshot() == untouched, "a lone site never emits roads into empty ground")
	var three = _road_fixture([{"position": Vector2i(30, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}, {"position": Vector2i(40, 150), "direction": Vector2i.UP}])
	var network = RuinPathsPass.new().generate(TerrainGenerationRun.new(three.world, three.context))
	check(network.trails == 2, "three reachable sites form a sparse connected network")
	_check_road_report(three.world, {"ruins": three.context.ruins, "paths": network})
	var pond = _road_fixture([{"position": Vector2i(30, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 60), "direction": Vector2i.LEFT}], [Rect2i(70, 25, 20, 55)])
	var detour = RuinPathsPass.new().generate(TerrainGenerationRun.new(pond.world, pond.context))
	check(detour.trails == 1 and detour.search_cells > 0, "bounded land routing reaches the same destination around a pond")
	_check_road_report(pond.world, {"ruins": pond.context.ruins, "paths": detour})
	var wide = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}], [Rect2i(84, 0, 24, 192)])
	untouched = wide.world.snapshot()
	var rejected = RuinPathsPass.new().generate(TerrainGenerationRun.new(wide.world, wide.context))
	check(rejected.trails == 0 and wide.world.snapshot() == untouched, "a water channel leaves no partial approach roads")
	for vertical in [false, true]:
		var exits = [{"position": Vector2i(40, 40), "direction": Vector2i.DOWN if vertical else Vector2i.RIGHT}, {"position": Vector2i(40, 150) if vertical else Vector2i(150, 40), "direction": Vector2i.UP if vertical else Vector2i.LEFT}]
		var water: Array[Rect2i] = [Rect2i(0, 84, 192, 6) if vertical else Rect2i(84, 0, 6, 192)]
		var narrow = _road_fixture(exits, water)
		untouched = narrow.world.snapshot()
		var disconnected = RuinPathsPass.new().generate(TerrainGenerationRun.new(narrow.world, narrow.context))
		check(disconnected.trails == 0 and disconnected.cells == 0 and disconnected.search_cells == 0, "separate islands are rejected before route search, even across narrow channels")
		check(narrow.world.snapshot() == untouched, "separate islands gain no generated decks or approach stubs")
	var chain = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}], [Rect2i(72, 0, 6, 192), Rect2i(112, 0, 6, 192)])
	untouched = chain.world.snapshot()
	var disconnected = RuinPathsPass.new().generate(TerrainGenerationRun.new(chain.world, chain.context))
	check(disconnected.trails == 0 and chain.world.snapshot() == untouched, "intermediate islands never cause automatic bridge chains")

func _enclosed_pools(world: WorldData) -> int:
	var visited = PackedByteArray()
	visited.resize(world.map_size * world.map_size)
	var bodies = 0
	for first in range(visited.size()):
		if visited[first] != 0 or world.get_cell(first % world.map_size, first / world.map_size, 0) != WorldTypes.Tile.WATER:
			continue
		bodies += 1
		var queue = PackedInt32Array([first])
		visited[first] = 1
		var head = 0
		while head < queue.size():
			var cell = queue[head]
			head += 1
			for offset in STEPS:
				var pos = Vector2i(cell % world.map_size, cell / world.map_size) + offset
				if not world.contains(pos):
					continue
				var next = pos.y * world.map_size + pos.x
				if visited[next] == 0 and world.get_cell(pos.x, pos.y, 0) == WorldTypes.Tile.WATER:
					visited[next] = 1
					queue.append(next)
	return bodies - 1 # The guaranteed outside ocean is one water body.

func _check_road_report(world: WorldData, report: Dictionary) -> void:
	for connection in report.paths.connections:
		check(report.ruins[connection.from].bounds.has_point(connection.start) and report.ruins[connection.to].bounds.has_point(connection.end), "every reported road joins entrances of its two actual sites")
		var visited = {connection.start: true}
		var queue: Array[Vector2i] = [connection.start]
		var head = 0
		while head < queue.size():
			var current = queue[head]
			head += 1
			for offset in STEPS:
				var next = current + offset
				if not visited.has(next) and world.has_cell(next.x, next.y, WorldTypes.Layer.PATH):
					visited[next] = true
					queue.append(next)
		check(visited.has(connection.end), "reported endpoints are connected by painted land paths")
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			if local.z != WorldTypes.Layer.PATH:
				continue
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if report.ruins.any(func(site): return site.bounds.has_point(pos)):
				continue
			var neighbors = 0
			for offset in STEPS:
				neighbors += int(world.has_cell(pos.x + offset.x, pos.y + offset.y, 1))
			check(neighbors >= 2, "outdoor roads have no loose ends in empty land")
			check(not (world.has_cell(pos.x + 1, pos.y, 1) and world.has_cell(pos.x, pos.y + 1, 1) and world.has_cell(pos.x + 1, pos.y + 1, 1)), "roads and junctions never widen to a two-by-two patch")

func _check_start(world: WorldData) -> void:
	var center = Vector2i(world.generation_info.start[0], world.generation_info.start[1])
	var profile = TerrainGenerationProfile.new()
	var half = maxi(1, floori(profile.clearing_radius(world.map_size) * 0.6))
	for y in range(center.y - half, center.y + half + 1):
		for x in range(center.x - half, center.x + half + 1):
			check(world.is_walkable(Vector2i(x, y)) and world.is_clear(x, y), "reserved start stays dry and clear")

func _check_sampling_border(world: WorldData) -> void:
	# Recipes include water outside the entire bounded coast deformation.
	# Landscape finishing must not cut islands to a rectangular margin.
	var margin = WorldTypes.CHUNK_SIZE
	var clear = true
	for y in range(world.map_size):
		for x in range(world.map_size):
			if mini(mini(x, y), mini(world.map_size - 1 - x, world.map_size - 1 - y)) < margin:
				clear = clear and world.get_cell(x, y, 0) == WorldTypes.Tile.WATER and world.is_clear(x, y)
	check(clear, "a full ocean ring keeps all land and decorations away from every map edge")

func _check_world(world: WorldData, report: Dictionary, town: bool = false) -> void:
	var size = world.map_size
	var center = Vector2i(world.generation_info.start[0], world.generation_info.start[1])
	var path_clearance = TerrainGenerationProfile.new().clearing_radius(size) + 8
	var walkable = PackedByteArray()
	walkable.resize(size * size)
	var forest_blocks = {}
	var land_count = 0
	var mud_count = 0
	for y in range(size):
		for x in range(size):
			var terrain = world.get_cell(x, y, 0)
			check(terrain in [WorldTypes.Tile.LAND, WorldTypes.Tile.WATER, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND], "natural terrain uses grass, mud, sand and water definitions")
			walkable[y * size + x] = int(world.is_walkable(Vector2i(x, y)))
			if terrain != WorldTypes.Tile.WATER:
				land_count += 1
				mud_count += int(terrain == WorldTypes.Tile.MUD)
				var block = Vector2i(x / 8, y / 8)
				if not forest_blocks.has(block):
					forest_blocks[block] = {"land": 0, "trees": 0}
				forest_blocks[block].land += 1
				if world.get_cell(x, y, 5) in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE]:
					forest_blocks[block].trees += 1
			if x == 0 or y == 0 or x == size - 1 or y == size - 1:
				check(terrain == WorldTypes.Tile.WATER, "outer border remains water")
	var reached = _reachable(walkable, size, center)
	var reachable_land = 0
	for value in reached:
		reachable_land += value
	check(reachable_land >= report.mainland_cells * 0.9, "the starting island remains accessible")
	check(mud_count == (report.soil.painted_mud_cells - report.beaches.replaced_mud_cells) and mud_count > land_count * 0.01 and mud_count < land_count * 0.3, "wet patches provide variety while grass remains dominant")
	var gap = 3 if town else 22
	if town:
		check(report.ruins.size() <= 6 and report.ruins.all(func(s): return s.get("village", false)), "bounded inhabited neighbourhoods")
	else:
		check(report.ruins.size() >= 1 and report.ruins.size() <= maxi(3, report.land_cells / 10000), "default ruins stay sparse")
	for a in range(report.ruins.size()):
		for b in range(a):
			check(not report.ruins[a].bounds.grow(gap).intersects(report.ruins[b].bounds.grow(gap)), "ruins have separation")
	var floors = 0
	var clean_floors = 0
	var interior_floors = 0
	var clean_interiors = 0
	var markets = report.ruins.filter(func(s): return Market.DISTRICTS.has(s.blueprint))
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			check(world.get_cell(pos.x, pos.y, 0) in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND], "generated objects stay on land")
			check(world.chunks[coords].objects[local] not in [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS, WorldTypes.Tile.BRIDGE], "generation places neither cultivated fields nor automatic bridges")
			if local.z == WorldTypes.Layer.PATH:
				check(reached[pos.y * size + pos.x] != 0 and pos.distance_squared_to(center) > path_clearance * path_clearance, "ruin paths are accessible and keep the starting area clear")
				if world.has_cell(pos.x + 1, pos.y, WorldTypes.Layer.PATH) and world.has_cell(pos.x, pos.y + 1, WorldTypes.Layer.PATH) and world.has_cell(pos.x + 1, pos.y + 1, WorldTypes.Layer.PATH):
					var square = Rect2i(pos, Vector2i(2, 2))
					check(markets.any(func(s): return s.bounds.encloses(square)), "only market forecourts widen beyond a one-cell trail")
			if local.z == WorldTypes.Layer.FLOOR:
				floors += 1
				clean_floors += int(world.chunks[coords].objects[local] == WorldTypes.Tile.CLEAN_FLOOR)
				var interior = true
				for d in [Vector2i.LEFT*2,Vector2i.RIGHT*2,Vector2i.UP*2,Vector2i.DOWN*2,Vector2i(-1,-1),Vector2i(1,-1),Vector2i(-1,1),Vector2i(1,1)]:
					interior = interior and world.has_cell(pos.x+d.x,pos.y+d.y,WorldTypes.Layer.FLOOR)
				if interior:
					interior_floors += 1
					clean_interiors += int(world.chunks[coords].objects[local] == WorldTypes.Tile.CLEAN_FLOOR)
				check(reached[pos.y * size + pos.x] != 0, "every ruin floor is accessible through openings")
			if local.z == WorldTypes.Layer.PLANT:
				for layer in range(1, 5):
					check(not world.has_cell(pos.x, pos.y, layer), "vegetation does not cover structural tiles")
	# The approved wear is concentrated at collapsed edges; small rooms can
	# have more than 20% edge wear while their intact interiors stay clean.
	check(floors > 0 and clean_floors > floors * 0.65, "clean floors predominate in generated ruins")
	check(interior_floors == 0 or clean_interiors >= interior_floors*0.90,"intact room interiors retain clean readable floors")
	var forest = false
	var meadow = false
	# Measure the same 16-cell area in overlapping windows. A natural stand
	# crossing an arbitrary bin boundary must not count as two sparse halves.
	for block in forest_blocks:
		var land = 0
		var trees = 0
		for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			var sample: Dictionary = forest_blocks.get(block + offset, {"land": 0, "trees": 0})
			land += sample.land
			trees += sample.trees
		if land < 180 or Rect2i(block * 8, Vector2i(16, 16)).grow(12).has_point(center):
			continue
		forest = forest or trees >= 12
		meadow = meadow or trees <= 1
	check(forest and meadow, "dense stands and natural clearings exist outside the reserved start")
	check(report.vegetation.bushes > 0 and report.vegetation.dead_trees > 0, "bushes and dead trees provide variety")

func _reachable(walkable: PackedByteArray, size: int, start: Vector2i = Vector2i(-1, -1)) -> PackedByteArray:
	var reached = PackedByteArray()
	reached.resize(walkable.size())
	var first = start.y * size + start.x if start.x >= 0 else (size / 2) * size + size / 2
	var queue = PackedInt32Array([first])
	reached[first] = 1
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		for step in STEPS:
			var x = cell % size + step.x
			var y = cell / size + step.y
			if x < 0 or y < 0 or x >= size or y >= size:
				continue
			var next = y * size + x
			if walkable[next] != 0 and reached[next] == 0:
				reached[next] = 1
				queue.append(next)
	return reached
