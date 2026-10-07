extends SceneTree

var failures = 0
const STEPS = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("GENERATION: " + message)

func _run():
	_check_ruin_layouts()
	_check_farm_layouts()
	_check_road_networks()
	_check_farm_fixtures()
	var generator = TerrainGenerator.new()
	var first = WorldData.new(128, 42)
	var second = WorldData.new(128, 42)
	check(generator.generate(first) == OK and generator.generate(second) == OK, "default generation succeeds")
	check(first.snapshot() == second.snapshot(), "full geography, ruins and vegetation repeat for the same seed")
	var original = first.snapshot()
	check(generator.generate(first) == ERR_ALREADY_IN_USE and first.snapshot() == original, "generation does not overwrite existing world data")
	var bad_profile = TerrainGenerationProfile.new()
	bad_profile.tree_density = -1.0
	var untouched = WorldData.new(128, 42)
	check(generator.generate(untouched, bad_profile) == ERR_INVALID_PARAMETER and untouched.chunks.is_empty(), "invalid profile rejected before mutation")
	var profile = TerrainGenerationProfile.new()
	profile.tree_density = 0.0
	profile.bush_density = 0.0
	profile.ruin_density = 0.0
	var bare = WorldData.new(128, 42)
	check(generator.generate(bare, profile) == OK, "profile can disable vegetation and ruins")
	check(_terrain(first) == _terrain(bare), "changing decoration settings preserves coastline and waterways")
	profile.mud_density = 0.0
	profile.beach_density = 0.0
	var grass_only = WorldData.new(128, 42)
	check(generator.generate(grass_only, profile) == OK and generator.report.soil.mud_cells == 0, "natural mud can be disabled")
	var geography_preserved = true
	for y in range(first.map_size):
		for x in range(first.map_size):
			geography_preserved = geography_preserved and (first.get_cell(x, y, 0) == WorldTypes.Tile.WATER) == (grass_only.get_cell(x, y, 0) == WorldTypes.Tile.WATER)
	check(geography_preserved, "soil settings preserve the exact land/water geography")
	for chunk in bare.chunks.values():
		check(chunk.objects.is_empty(), "disabled decorations leave no objects")
	for size in [16, 32, 64, 127]:
		var small = WorldData.new(size, 2147483647)
		check(generator.generate(small) == OK, "small and non-chunk-aligned dimensions supported")
		_check_start(small)
		_check_ocean_margin(small)
	# Maximum roughness, a large clearing and odd dimensions must keep the ring.
	var rough = TerrainGenerationProfile.new()
	rough.coast_roughness = 0.8
	rough.starting_clearance = 32
	rough.tree_density = 0.0
	rough.bush_density = 0.0
	rough.ruin_density = 0.0
	for size in [16, 63, 128, 257]:
		for seed_value in [0, 42, 12345, 2147483647]:
			var edge_world = WorldData.new(size, seed_value)
			check(generator.generate(edge_world, rough) == OK, "extreme supported geography generates")
			_check_ocean_margin(edge_world)
	var document = SaveService.encode(first)
	var restored = SaveService.decode(JSON.parse_string(JSON.stringify(document)))
	check(restored.error == OK, "generation metadata and decorated world validate through JSON")
	if restored.error == OK:
		check(restored.world.snapshot() == first.snapshot(), "all generated data survives save round trip")
	var old_document = document.duplicate(true)
	old_document.world.erase("generation")
	check(SaveService.decode(old_document).error == OK, "older saves without generation metadata remain supported")
	var legacy_document = SaveService.encode(grass_only)
	legacy_document.content_ids.resize(TileCatalog.LEGACY_CORE_COUNT)
	legacy_document.world.generation.profile.erase("mud_density")
	legacy_document.world.generation.profile.erase("island_density")
	legacy_document.world.generation.profile.erase("farm_density")
	legacy_document.world.generation.profile.erase("beach_density")
	grass_only.set_cell(64, 64, 1, WorldTypes.Tile.MUD_ROAD)
	legacy_document.world.chunks = grass_only.snapshot().chunks
	for old_version in [2, 3, 4, 5, 6]:
		var old_generated = legacy_document.duplicate(true)
		old_generated.world.generation.version = old_version
		var previous = SaveService.decode(JSON.parse_string(JSON.stringify(old_generated)))
		check(previous.error == OK, "previous generated saves remain supported")
		if previous.error == OK:
			check(previous.world.generation_info.version == old_version and previous.world.snapshot().chunks == grass_only.snapshot().chunks, "loading preserves the original generator version and all stored cells")
			check(previous.world.generation_info.profile.mud_density == 0.0 and previous.world.get_cell(64, 64, 1) == WorldTypes.Tile.MUD_ROAD, "historical profiles and mud-road cells remain readable")
	for old_version in [7, 8]:
		var previous_paths = document.duplicate(true)
		previous_paths.world.generation.version = old_version
		previous_paths.world.generation.profile.erase("island_density")
		previous_paths.world.generation.profile.erase("farm_density")
		previous_paths.world.generation.profile.erase("beach_density")
		var loaded_paths = SaveService.decode(JSON.parse_string(JSON.stringify(previous_paths)))
		check(loaded_paths.error == OK and loaded_paths.world.snapshot().chunks == first.snapshot().chunks and loaded_paths.world.generation_info.version == old_version, "version-7/8 terrain and stored paths load without regeneration")
		if loaded_paths.error == OK:
			check(loaded_paths.world.generation_info.profile.island_density == 0.0, "historical worlds retain their island setting")
	var previous_islands = document.duplicate(true)
	previous_islands.world.generation.version = 9
	previous_islands.world.generation.profile.erase("farm_density")
	previous_islands.world.generation.profile.erase("beach_density")
	var loaded_islands = SaveService.decode(JSON.parse_string(JSON.stringify(previous_islands)))
	check(loaded_islands.error == OK and loaded_islands.world.snapshot().chunks == first.snapshot().chunks and loaded_islands.world.generation_info.profile.farm_density == 0.0, "version-9 islands load without adding farms or regenerating cells")
	var previous_farms = document.duplicate(true)
	previous_farms.world.generation.version = 10
	previous_farms.world.generation.profile.erase("beach_density")
	var loaded_farms = SaveService.decode(JSON.parse_string(JSON.stringify(previous_farms)))
	check(loaded_farms.error == OK and loaded_farms.world.snapshot().chunks == first.snapshot().chunks and loaded_farms.world.generation_info.version == 10, "version-10 farms load without changing stored layouts or cells")
	var invalid = document.duplicate(true)
	invalid.world.generation.profile.max_ruins = 1000000000000.0
	check(SaveService.decode(invalid).error != OK, "untrusted oversized profile rejected")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.erase("mud_density")
	check(SaveService.decode(invalid).error != OK, "current generator metadata requires its soil setting")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.mud_density = -1.0
	check(SaveService.decode(invalid).error != OK, "invalid mud density rejected")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.erase("island_density")
	check(SaveService.decode(invalid).error != OK, "current metadata requires its island setting")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.island_density = -1.0
	check(SaveService.decode(invalid).error != OK, "invalid island density rejected")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.erase("farm_density")
	check(SaveService.decode(invalid).error != OK, "current metadata requires its farm setting")
	invalid = document.duplicate(true)
	invalid.world.generation.profile.farm_density = -1.0
	check(SaveService.decode(invalid).error != OK, "invalid farm density rejected")
	invalid = document.duplicate(true)
	invalid.world.generation.start = [-1, 0]
	check(SaveService.decode(invalid).error != OK, "out of bounds generation start rejected")
	for seed_value in [1, 42, 12345, 99]:
		var world = WorldData.new(256, seed_value)
		var started = Time.get_ticks_msec()
		check(generator.generate(world) == OK, "sample seed generates")
		print("GENERATION_SAMPLE: ", JSON.stringify({"seed": seed_value, "elapsed_ms": Time.get_ticks_msec() - started, "rivers": generator.report.rivers, "ponds": generator.report.ponds, "soil": generator.report.soil, "beaches": generator.report.beaches, "islands": generator.report.islands.size(), "coast_islands": generator.report.coast_islands, "ruins": generator.report.ruins.size(), "ruin_layouts": generator.report.ruins.map(func(site): return site.blueprint), "paths": generator.report.paths, "farms": generator.report.farms.sites.size(), "vegetation": generator.report.vegetation, "timings_ms": generator.report.timings_ms}))
		check(not generator.report.farms.sites.is_empty(), "sample maps include at least one sparse fenced farm with crops")
		check(not generator.report.ruins.is_empty() and generator.report.ruins[0].blueprint in RuinBlueprints.large().map(func(plan): return plan.id), "sample maps include a larger landmark")
		check(generator.report.islands.filter(func(island): return island.cells >= 512).size() >= 2, "sample maps include separated substantial islands")
		check(generator.report.coast_islands >= 2 and generator.report.rivers == 0 and generator.report.ponds > 0, "independently formed islands contain pools without river cuts")
		check(_enclosed_pools(world) >= generator.report.ponds, "generated pools are enclosed water bodies separate from the sea")
		check(generator.report.paths.trails > 0 and generator.report.paths.cells >= 36, "sample roads connect actual sites over useful distances")
		check(not generator.report.paths.bridges.is_empty(), "sample road networks bridge sea gaps between separate islands")
		_check_road_report(world, generator.report)
		_check_bridges(world, generator.report.paths)
		_check_farms(world, generator.report)
		_check_start(world)
		_check_ocean_margin(world)
		_check_world(world, generator.report)
	print("GENERATION_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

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

func _check_farm_layouts() -> void:
	# Exercise concave outlines and internal partitions in every gate direction.
	for size in [Vector2i(12, 9), Vector2i(18, 12), Vector2i(26, 17)]:
		for style in range(FarmLayouts.NAMES.size()):
			var layout = FarmLayouts.compose(size, style)
			check(layout.footprint.size() < size.x * size.y, "farm silhouettes include deliberate setbacks rather than rectangle-only plots")
			for index in range(layout.outline.size()):
				var next: Vector2i = layout.outline[(index + 1) % layout.outline.size()]
				var pos: Vector2i = layout.outline[index]
				check(absi(next.x - pos.x) + absi(next.y - pos.y) == 1, "every shaped fence follows one connected orthogonal outline")
			for step in STEPS:
				var gate = FarmLayouts.gate(layout, size / 2 + step * 40)
				check(not gate.is_empty(), "all farm shapes have an entrance from each side")
				if gate.is_empty():
					continue
				for distance in range(1, 4):
					check(not layout.mask.has(gate.position + gate.direction * distance), "farm entrances leave a clear outward approach")
				var cultivation = FarmLayouts.cultivation(layout, gate)
				check(not cultivation.beds.is_empty(), "small and large shaped farms retain useful crop beds")
				var fixture = _road_fixture([])
				fixture.context.cultivated.resize(fixture.context.land.size())
				var area = Rect2i(Vector2i(30, 50), size)
				var rng = RandomNumberGenerator.new()
				rng.seed = 42
				FarmsPass.new()._stamp(fixture.world, fixture.context, area, {"position": gate.position + area.position, "direction": gate.direction}, 0, rng, layout, cultivation)
				var reached = _farm_reachable(fixture.world, layout.footprint.map(func(pos): return pos + area.position), gate.position + area.position)
				for opening in cultivation.gates:
					check(reached.has(area.position + opening), "all parcel gates connect through grass aisles inside the field")
				for bed in cultivation.beds:
					for x in range(bed.position.x, bed.end.x):
						check(reached.has(area.position + Vector2i(x, bed.position.y)), "every bed in a concave or divided farm is reachable through its gate")
	# Empty corners belong to natural ground, not the plot's bounding rectangle.
	var fixture = _road_fixture([])
	var layout = FarmLayouts.compose(Vector2i(26, 17), 1)
	var area = Rect2i(Vector2i(30, 70), layout.size)
	var water: Vector2i = area.position + Vector2i(25, 0)
	fixture.world.set_cell(water.x, water.y, 0, WorldTypes.Tile.WATER)
	fixture.context.land[water.y * fixture.context.size + water.x] = 0
	fixture.context.find_islands()
	var pass_instance = FarmsPass.new()
	check(pass_instance._valid_site(fixture.world, fixture.context, area, layout, fixture.context.island_at(area.position)), "unused corners may retain natural water beyond the shaped plot's dry margin")
	var occupied: Vector2i = area.position + Vector2i(4, 4)
	fixture.world.set_cell(occupied.x, occupied.y, 0, WorldTypes.Tile.WATER)
	check(not pass_instance._valid_site(fixture.world, fixture.context, area, layout, fixture.context.island_at(area.position)), "shaped plots still reject water under their actual footprint")

func _farm_reachable(world: WorldData, footprint: Array, gate: Vector2i) -> Dictionary:
	var mask = {}
	for pos in footprint:
		mask[pos] = true
	var reached = {gate: true}
	var queue: Array[Vector2i] = [gate]
	var head = 0
	while head < queue.size():
		var current = queue[head]
		head += 1
		for step in STEPS:
			var next = current + step
			if mask.has(next) and not reached.has(next) and world.is_walkable(next):
				reached[next] = true
				queue.append(next)
	return reached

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
	var context = TerrainGenerationContext.new(world, TerrainGenerationProfile.new())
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

func _check_road_networks() -> void:
	var starts = [Vector2i(150, 40), Vector2i(30, 40), Vector2i(40, 150), Vector2i(40, 30)]
	var ends = [Vector2i(30, 60), Vector2i(150, 60), Vector2i(60, 30), Vector2i(60, 150)]
	for index in range(STEPS.size()):
		var direction: Vector2i = STEPS[index]
		var fixture = _road_fixture([{"position": starts[index], "direction": direction}, {"position": ends[index], "direction": -direction}])
		var before = _terrain(fixture.world)
		var counts = RuinPathsPass.new().generate(fixture.world, fixture.context)
		check(counts.trails == 1 and counts.cells > 36, "distant entrances connect in every orientation instead of arbitrary short extensions")
		check(before == _terrain(fixture.world), "roads and bridges never repaint the geography")
		check(fixture.world.has_cell(starts[index].x + direction.x, starts[index].y + direction.y, 1), "a route leaves along its entrance tangent")
		_check_road_report(fixture.world, {"ruins": fixture.context.ruins, "paths": counts})
	var single = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}])
	var untouched = single.world.snapshot()
	var isolated = RuinPathsPass.new().generate(single.world, single.context)
	check(isolated.trails == 0 and isolated.cells == 0 and single.world.snapshot() == untouched, "a lone site never emits roads into empty ground")
	var three = _road_fixture([{"position": Vector2i(30, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}, {"position": Vector2i(40, 150), "direction": Vector2i.UP}])
	var network = RuinPathsPass.new().generate(three.world, three.context)
	check(network.trails == 2, "three reachable sites form a sparse connected network")
	_check_road_report(three.world, {"ruins": three.context.ruins, "paths": network})
	var pond = _road_fixture([{"position": Vector2i(30, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 60), "direction": Vector2i.LEFT}], [Rect2i(70, 25, 20, 55)])
	var detour = RuinPathsPass.new().generate(pond.world, pond.context)
	check(detour.trails == 1 and detour.search_cells > 0 and detour.bridges.is_empty(), "bounded land routing reaches the same destination around a pond")
	_check_road_report(pond.world, {"ruins": pond.context.ruins, "paths": detour})
	var wide = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}], [Rect2i(84, 0, 24, 192)])
	untouched = wide.world.snapshot()
	var rejected = RuinPathsPass.new().generate(wide.world, wide.context)
	check(rejected.trails == 0 and rejected.bridges.is_empty() and wide.world.snapshot() == untouched, "an unbridgeable channel leaves no partial approach roads or bridge stubs")
	for vertical in [false, true]:
		var exits = [{"position": Vector2i(40, 40), "direction": Vector2i.DOWN if vertical else Vector2i.RIGHT}, {"position": Vector2i(40, 150) if vertical else Vector2i(150, 40), "direction": Vector2i.UP if vertical else Vector2i.LEFT}]
		var water: Array[Rect2i] = [Rect2i(0, 84, 192, 6) if vertical else Rect2i(84, 0, 6, 192)]
		var narrow = _road_fixture(exits, water)
		var before = _terrain(narrow.world)
		var linked = RuinPathsPass.new().generate(narrow.world, narrow.context)
		check(linked.trails == 1 and linked.bridges.size() == 1, "islands connect with one straight bridge in either orientation")
		check(before == _terrain(narrow.world), "bridge decks preserve their water cells")
		_check_bridges(narrow.world, linked)
		_check_road_report(narrow.world, {"ruins": narrow.context.ruins, "paths": linked})
	var chain = _road_fixture([{"position": Vector2i(40, 40), "direction": Vector2i.RIGHT}, {"position": Vector2i(150, 40), "direction": Vector2i.LEFT}], [Rect2i(72, 0, 6, 192), Rect2i(112, 0, 6, 192)])
	var linked = RuinPathsPass.new().generate(chain.world, chain.context)
	check(linked.trails == 1 and linked.bridges.size() == 2, "one road can cross an intermediate island using two complete bridges")
	_check_bridges(chain.world, linked)
	_check_road_report(chain.world, {"ruins": chain.context.ruins, "paths": linked})
	var single_landmass = TerrainGenerationProfile.new()
	single_landmass.island_density = 0.0
	var world = WorldData.new(256, 42)
	var generator = TerrainGenerator.new()
	check(generator.generate(world, single_landmass) == OK and generator.report.coast_islands == 1, "profiles can select a single landmass instead of an archipelago")

func _check_farm_fixtures() -> void:
	var exits = [{"position": Vector2i(35, 45), "direction": Vector2i.RIGHT}]
	var first = _road_fixture(exits)
	var second = _road_fixture(exits)
	var terrain = _terrain(first.world)
	var farms = FarmsPass.new().generate(first.world, first.context)
	var repeated = FarmsPass.new().generate(second.world, second.context)
	check(not farms.sites.is_empty(), "settlement on clear dry ground gains a fenced farm")
	check(first.world.snapshot() == second.world.snapshot() and farms == repeated, "farms, fence wear and access repeat for the same seed")
	check(terrain == _terrain(first.world), "farms preserve every original land, mud and water cell")
	_check_farms(first.world, {"farms": farms, "ruins": first.context.ruins})
	var disabled = _road_fixture(exits)
	disabled.context.profile.farm_density = 0.0
	var untouched = disabled.world.snapshot()
	check(FarmsPass.new().generate(disabled.world, disabled.context).sites.is_empty() and disabled.world.snapshot() == untouched, "disabled farms leave all cells untouched")
	var blocked = _road_fixture(exits)
	for y in range(5, 100):
		for x in range(5, 100):
			blocked.world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	untouched = blocked.world.snapshot()
	check(FarmsPass.new().generate(blocked.world, blocked.context).sites.is_empty() and blocked.world.snapshot() == untouched, "infeasible farms leave no orphan paths or partial fences")
	var saved = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(first.world))))
	check(saved.error == OK and saved.world.snapshot() == first.world.snapshot(), "farm soil, crop stages and fences survive saves")
	var generator = TerrainGenerator.new()
	var decorated = WorldData.new(256, 42)
	var undecorated = WorldData.new(256, 42)
	check(generator.generate(decorated) == OK, "farm isolation fixture generates")
	var previous_report = generator.report.duplicate(true)
	var profile = TerrainGenerationProfile.new()
	profile.farm_density = 0.0
	check(generator.generate(undecorated, profile) == OK and generator.report.farms.sites.is_empty(), "farm profile disables fields without disabling ruins")
	check(_terrain(decorated) == _terrain(undecorated) and previous_report.ruins == generator.report.ruins and previous_report.paths == generator.report.paths, "farm settings preserve exact geography, ruin layouts and the main road/bridge network")

func _check_farms(world: WorldData, report: Dictionary) -> void:
	var totals = {"soil": 0, "crops": 0, "fences": 0}
	for farm in report.farms.sites:
		var source: Vector2i = farm.source
		check(report.ruins[farm.site].bounds.has_point(source), "farm access starts at the associated ruin entrance")
		check(farm.bounds.has_point(farm.gate) and not world.has_cell(farm.gate.x, farm.gate.y, WorldTypes.Layer.FENCE) and world.is_walkable(farm.gate), "farm gate stays open and walkable")
		check(farm.access[0] == source and farm.access[-1] == farm.gate and farm.access.size() <= FarmsPass.MAX_ACCESS_LENGTH, "every farm has a complete bounded access path")
		for index in range(farm.access.size()):
			var pos: Vector2i = farm.access[index]
			check(world.has_cell(pos.x, pos.y, WorldTypes.Layer.PATH) and world.is_walkable(pos), "farm access is painted and navigable")
			if index > 0:
				check(absi(pos.x - farm.access[index - 1].x) + absi(pos.y - farm.access[index - 1].y) == 1, "farm access remains a connected one-cell path")
		for row in farm.rows:
			check(farm.bounds.grow(-2).encloses(row.bounds) and row.bounds.size.y == 1, "crop beds leave grass aisles and an inside fence margin")
		var reached = _farm_reachable(world, farm.footprint, farm.gate)
		for opening in farm.gates:
			check(reached.has(opening), "outer and internal farm gates remain connected inside the plot")
		for pos in farm.footprint:
			check(farm.bounds.has_point(pos) and world.get_cell(pos.x, pos.y, 0) in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD], "shaped farm footprints stay on dry natural ground")
			var floor_tile = world.get_cell(pos.x, pos.y, WorldTypes.Layer.FLOOR)
			var plant = world.get_cell(pos.x, pos.y, WorldTypes.Layer.PLANT)
			check(plant not in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE, WorldTypes.Tile.BUSH], "trees and wild bushes do not obscure farm beds or aisles")
			if floor_tile == WorldTypes.Tile.TILLED_SOIL:
				check(reached.has(pos), "every generated crop bed is reachable without leaving the field")
				totals.soil += 1
			if plant in [WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
				check(floor_tile == WorldTypes.Tile.TILLED_SOIL and world.is_walkable(pos), "crop plants have separate soil beneath and remain accessible")
				totals.crops += 1
			if world.has_cell(pos.x, pos.y, WorldTypes.Layer.FENCE):
				check(not world.is_walkable(pos), "intact fences block movement while gates allow access")
				totals.fences += 1
	check(totals.soil == report.farms.soil_cells and totals.crops == report.farms.crop_cells and totals.fences == report.farms.fence_cells, "farm report describes the actual saved crop, soil and fence cells")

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
		check(visited.has(connection.end), "reported endpoints are connected by painted road cells, including bridge decks")
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			if local.z != WorldTypes.Layer.PATH:
				continue
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if report.ruins.any(func(site): return site.bounds.has_point(pos)) or report.get("farms", {}).get("sites", []).any(func(farm): return farm.bounds.has_point(pos)):
				continue
			var neighbors = 0
			for offset in STEPS:
				neighbors += int(world.has_cell(pos.x + offset.x, pos.y + offset.y, 1))
			check(neighbors >= 2, "outdoor roads have no loose ends in empty land")
			check(not (world.has_cell(pos.x + 1, pos.y, 1) and world.has_cell(pos.x, pos.y + 1, 1) and world.has_cell(pos.x + 1, pos.y + 1, 1)), "roads and junctions never widen to a two-by-two patch")

func _check_bridges(world: WorldData, paths: Dictionary) -> void:
	for span in paths.bridges:
		check(span.water_cells >= 1 and span.water_cells <= BridgeCrossings.MAX_WATER_CELLS, "bridge water spans are bounded")
		check(world.get_cell(span.start.x, span.start.y, 0) != WorldTypes.Tile.WATER and world.get_cell(span.end.x, span.end.y, 0) != WorldTypes.Tile.WATER, "both bridge abutments are on land")
		var length = abs(span.end.x - span.start.x) + abs(span.end.y - span.start.y)
		for index in range(length + 1):
			var pos: Vector2i = span.start + span.direction * index
			check(world.get_cell(pos.x, pos.y, 1) == WorldTypes.Tile.BRIDGE and world.is_walkable(pos), "every bridge section is a continuous walkable deck")
			if index > 0 and index < length:
				check(world.get_cell(pos.x, pos.y, 0) == WorldTypes.Tile.WATER, "the bridge crosses water in a straight line")

func _check_start(world: WorldData) -> void:
	var center = Vector2i(world.map_size / 2, world.map_size / 2)
	var profile = TerrainGenerationProfile.new()
	var half = maxi(1, floori(profile.clearing_radius(world.map_size) * 0.6))
	for y in range(center.y - half, center.y + half + 1):
		for x in range(center.x - half, center.x + half + 1):
			check(world.is_walkable(Vector2i(x, y)) and world.is_clear(x, y), "reserved start stays dry and clear")

func _check_ocean_margin(world: WorldData) -> void:
	var margin = TerrainGenerationProfile.new().ocean_margin(world.map_size)
	var clear = true
	for y in range(world.map_size):
		for x in range(world.map_size):
			if mini(mini(x, y), mini(world.map_size - 1 - x, world.map_size - 1 - y)) < margin:
				clear = clear and world.get_cell(x, y, 0) == WorldTypes.Tile.WATER and world.is_clear(x, y)
	check(clear, "a full ocean ring keeps all land and decorations away from every map edge")

func _check_world(world: WorldData, report: Dictionary) -> void:
	var size = world.map_size
	var center = Vector2i(size / 2, size / 2)
	var path_clearance = TerrainGenerationProfile.new().clearing_radius(size) + 8
	var walkable = PackedByteArray()
	walkable.resize(size * size)
	var forest_blocks = {}
	var land_count = 0
	var mud_count = 0
	for y in range(size):
		for x in range(size):
			var terrain = world.get_cell(x, y, 0)
			check(terrain in [WorldTypes.Tile.LAND, WorldTypes.Tile.WATER, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND], "natural terrain uses grass, mud, sand, damp sand and water definitions")
			walkable[y * size + x] = int(world.is_walkable(Vector2i(x, y)))
			if terrain != WorldTypes.Tile.WATER:
				land_count += 1
				mud_count += int(terrain == WorldTypes.Tile.MUD)
				var block = Vector2i(x / 16, y / 16)
				if not forest_blocks.has(block):
					forest_blocks[block] = {"land": 0, "trees": 0}
				forest_blocks[block].land += 1
				if world.get_cell(x, y, 5) in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE]:
					forest_blocks[block].trees += 1
			if x == 0 or y == 0 or x == size - 1 or y == size - 1:
				check(terrain == WorldTypes.Tile.WATER, "outer border remains water")
	var reached = _reachable(walkable, size)
	var reachable_land = 0
	for value in reached:
		reachable_land += value
	check(reachable_land >= report.mainland_cells * 0.9, "the starting island remains accessible; linked islands add reachable land")
	check(mud_count == report.soil.mud_cells and mud_count > land_count * 0.01 and mud_count < land_count * 0.3, "wet patches provide variety while grass remains dominant")
	check(report.ruins.size() >= 1 and report.ruins.size() <= 3, "default ruins stay sparse")
	for a in range(report.ruins.size()):
		for b in range(a):
			check(not report.ruins[a].bounds.grow(22).intersects(report.ruins[b].bounds.grow(22)), "ruins have separation")
	var floors = 0
	var clean_floors = 0
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			check(world.get_cell(pos.x, pos.y, 0) in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND] or (local.z == WorldTypes.Layer.PATH and world.chunks[coords].objects[local] == WorldTypes.Tile.BRIDGE), "only bridge decks may occupy water")
			if local.z == WorldTypes.Layer.PATH:
				check(reached[pos.y * size + pos.x] != 0 and pos.distance_squared_to(center) > path_clearance * path_clearance, "ruin paths are accessible and keep the starting area clear")
				check(not (world.has_cell(pos.x + 1, pos.y, WorldTypes.Layer.PATH) and world.has_cell(pos.x, pos.y + 1, WorldTypes.Layer.PATH) and world.has_cell(pos.x + 1, pos.y + 1, WorldTypes.Layer.PATH)), "ruin paths remain one cell wide through bends")
			if local.z == WorldTypes.Layer.FLOOR and world.chunks[coords].objects[local] != WorldTypes.Tile.TILLED_SOIL:
				floors += 1
				clean_floors += int(world.chunks[coords].objects[local] == WorldTypes.Tile.CLEAN_FLOOR)
				check(reached[pos.y * size + pos.x] != 0, "every ruin floor is accessible through openings")
			if local.z == WorldTypes.Layer.PLANT and world.chunks[coords].objects[local] not in [WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
				for layer in range(1, 5):
					check(not world.has_cell(pos.x, pos.y, layer), "vegetation does not cover structural tiles")
	check(floors > 0 and clean_floors > floors * 0.8, "clean floors predominate in generated ruins")
	var forest = false
	var meadow = false
	for block in forest_blocks:
		if forest_blocks[block].land < 180 or Rect2i(block * 16, Vector2i(16, 16)).grow(12).has_point(center):
			continue
		forest = forest or forest_blocks[block].trees >= 12
		meadow = meadow or forest_blocks[block].trees <= 1
	check(forest and meadow, "dense stands and natural clearings exist outside the reserved start")
	check(report.vegetation.bushes > 0 and report.vegetation.dead_trees > 0, "bushes and dead trees provide variety")

func _reachable(walkable: PackedByteArray, size: int) -> PackedByteArray:
	var reached = PackedByteArray()
	reached.resize(walkable.size())
	var first = (size / 2) * size + size / 2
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
