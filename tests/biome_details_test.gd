extends SceneTree

func _initialize() -> void:
	var visuals = TileVisuals.new()
	var library = visuals.mesh_objects
	var kinds = {}
	for name in ["woodland-details","island-details","biome-details"]:
		var path = "res://asset/vegetation/" + name + "/details.json"
		var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		for variant in source.variants: kinds[variant.kind] = true
	var okay = library.valid and kinds.size() == library.detail_kinds.size()
	for kind in library.detail_kinds:
		okay = okay and kinds.has(kind) and library.presets.has("detail:" + kind)
	# Compare a loaded root, the independent map worker, and its immutable
	# caster preset using the same geography. A local clock cannot change it.
	var cell = Vector2i(31,17)
	var world = WorldData.new(64,99)
	world.set_cell(cell.x,cell.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	world.climate_enabled = true
	var job = OverviewMapJob.new()
	job.climate = true
	job.climate_seed = world.climate_seed
	job.tree_preset = library.presets["woodland:tree"]
	job.tree_families = library.presets
	var seen = {}
	for latitude in [-61,-25,-8,8,25,45,61,77]:
		world.climate_offset = WorldGeography.cell_at(-40,latitude)-cell
		var roots = {}
		job._collect_roots(world.chunks,Vector2i.ZERO,roots,Rect2i(0,0,64,64),world.climate_offset)
		var id = visuals.mesh_preset(WorldTypes.Tile.TREE,world,cell)
		var actual = MeshObjectBuilder.variant_for(roots[cell],cell,world.world_seed)
		var expected = MeshObjectBuilder.variant_for(library.presets[id],cell,world.world_seed)
		okay = okay and actual.art == expected.art and actual.parts == expected.parts
		seen[id] = true
	okay = okay and seen.size() >= 4 and seen.has("woodland:tree")
	okay = okay and _check_grove_ranks() and _check_herb_ranks()
	var steps = {"woodland:tree":3, "biome:acacia":8, "biome:acacia-young":8, "biome:spruce":4,
		"biome:spruce-young":4, "biome:tropical":9, "biome:juniper":6, "biome:palm":2, "biome:tropical-subcanopy":1}
	for key in steps:
		okay = okay and _check_woodland_mix(library.presets[key], steps[key])
	okay = okay and _check_rainforest_stands(library.presets) and _check_rainforest_layers(library)
	okay = okay and _check_palm_stands(library.presets["biome:palm"])
	okay = okay and _check_local_shapes(library.presets["detail:fern"])
	okay = okay and _check_tidal_seedlings(visuals)
	okay = okay and _check_upper_beach(visuals)
	okay = okay and _check_rainforest_margin(visuals) and _check_tropical_ground(visuals)
	okay = okay and _check_bilberry_cover(visuals)
	okay = okay and _check_flowering_glades(visuals)
	okay = okay and _check_dry_tree_litter(visuals) and _check_dry_hollow(visuals)
	okay = okay and _check_sedge_bank(visuals)
	okay = okay and _check_tundra_pockets(visuals)
	okay = okay and _check_regional_tufts(visuals)
	okay = okay and _check_front_gardens(visuals)
	print("BIOME_DETAILS_RESULT: ", "PASS" if okay else "FAIL", "; habitat detail kinds=",kinds.size(),"; sampled tree families=",seen.keys())
	quit(int(not okay))

func _check_front_gardens(visuals: TileVisuals) -> bool:
	const Art = preload("res://core/world/settlement_art.gd")
	var world = WorldData.new(96, 41)
	var library = visuals.mesh_objects
	var sizes = {}
	for entry in library.lightloom_entries: sizes[entry.bundle.id] = entry.bundle.native_size
	# A wind-pruned slope can carry broad, low trees. It should offer
	# more silhouettes than the narrow strip alongside a building.
	for family in ["woodland:tree", "biome:spruce-young", "biome:tropical-subcanopy",
			"biome:acacia-young", "biome:palm", "biome:juniper"]:
		var hills = library.presets["hill:" + family]
		if hills.variants.size() <= library.presets["yard:" + family].variants.size(): return false
		var limit = 38 if family == "woodland:tree" else 34
		for tree in hills.variants:
			if sizes[tree.art].y > limit or tree not in library.presets[family].variants: return false
	# A diagonal pack is easy to lose behind the next chunk's canopy.
	# Probe both corners and both snapshot formats, including the first
	# column that the tree should leave alone.
	for dx in [-1, 1]:
		var pack = Vector2i(31 if dx < 0 else 64, 31)
		var chunk = WorldChunkData.new()
		var at = WorldData.chunk_at(pack)
		var index = 31 * 32 + (31 if dx < 0 else 0)
		chunk.decorate(index, Art.Finish.NONE, Art.exterior_id("parcel"))
		for source in [{at:chunk}, {at:{"settlement":chunk.settlement}}]:
			for steps in [1, 3]:
				if not TileVisuals._in_front(source, pack + Vector2i(-dx, steps)): return false
			if TileVisuals._in_front(source, pack + Vector2i(-dx * 2, 1)): return false
			if TileVisuals._in_front(source, pack + Vector2i(-dx, 4)): return false
		chunk.decorate(index, Art.Finish.NONE, Art.YARD)
		if TileVisuals._in_front({at:chunk}, pack + Vector2i(-dx, 1)): return false
	# The well and the tree in front of it belong to different chunks.
	var root = Vector2i(37,32)
	var seat = root + Vector2i.UP
	world.set_cell(root.x, root.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var upper = WorldChunkData.new()
	var local = seat - WorldData.chunk_at(seat) * WorldTypes.CHUNK_SIZE
	upper.decorate(local.y * WorldTypes.CHUNK_SIZE + local.x, Art.Finish.TIMBER, Art.FIXTURES.find("well"))
	world.chunks[WorldData.chunk_at(seat)] = upper
	var job = OverviewMapJob.new()
	job.tree_families = library.presets
	job.tree_preset = library.presets["woodland:tree"]
	job.climate_seed = world.climate_seed
	var source = {}
	for coord in world.chunks:
		var chunk: WorldChunkData = world.chunks[coord]
		source[coord] = {"objects":chunk.objects, "settlement":chunk.settlement, "terrain":chunk.terrain}
	for latitude in [0, 8, 25, 45, 61, 77]:
		world.climate_enabled = latitude != 0
		world.climate_offset = WorldGeography.cell_at(0, latitude) - root
		job.climate = world.climate_enabled
		var family = visuals.mesh_preset(WorldTypes.Tile.TREE, world, root)
		if not family.begins_with("yard:") or not library.presets.has(family): return false
		var roots = {}
		job._collect_roots(source, Vector2i.ZERO, roots, Rect2i(0,0,96,96), world.climate_offset)
		var layout = MeshObjectBuilder.Layout.new(visuals, world, Vector2i.ONE, world.world_seed)
		var drawing = layout.plant(root, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE).variant
		if MeshObjectBuilder.variant_for(roots[root], root, world.world_seed).art != drawing.art: return false
		if sizes[drawing.art].x > 32 or sizes[drawing.art].y > 32: return false
	return true

func _check_regional_tufts(visuals: TileVisuals) -> bool:
	var world = WorldData.new(96, 99)
	world.climate_enabled = true
	for y in range(3):
		for x in range(3):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	var seam = Rect2i(24, 35, 16, 26)
	var side_by_side = 0
	for y in range(36, 61, 6):
		world.set_cell(32, y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	for place in [Vector2i(0, 8), Vector2i(-40, 25), Vector2i(0, 25), Vector2i(0, 61), Vector2i(0, 77)]:
		world.climate_offset = WorldGeography.cell_at(place.x, place.y) - seam.get_center()
		var shared: Array[Dictionary] = []
		var pairs = 0
		for owner in [Vector2i(0, 1), Vector2i(1, 1)]:
			var snapshot = world.capture_region(owner)
			var field = IslandGround.new(snapshot, owner)
			var items = WoodlandDetails.build(snapshot, owner, visuals, field)
			var across = items.filter(func(item): return seam.has_point(item.cell))
			if owner.x == 0: shared = across
			elif shared != across: return false
			var layout = MeshObjectBuilder.Layout.new(visuals, snapshot, owner, world.world_seed)
			var roots = {}
			for item in items:
				if WorldData.chunk_at(item.cell) != owner or not item.get("groundcover", false): continue
				if item.get("habitat", "") not in ["meadow", "bedrock-edge", "forest-edge"]: continue
				if field._trail(item.cell) > 0.45 or field.is_blocked(item.cell): return false
				for d in [Vector2i.LEFT, Vector2i.UP, Vector2i(-1,-1), Vector2i(1,-1)]:
					var other = roots.get(item.cell + d)
					if other and other.group == item.group and other.kind != item.kind: pairs += 1
					if d == Vector2i.LEFT and other and other.group == item.group:
						var delta: float = layout.detail(item).transform.origin.x - layout.detail(other).transform.origin.x
						if absf(delta * WorldTypes.PIXELS_PER_UNIT - WorldTypes.CELL_PIXELS) > 4.0: return false
						side_by_side += 1
				roots[item.cell] = item
		if shared.is_empty() or pairs == 0: return false
	if side_by_side == 0: return false
	# On an unobstructed boreal meadow a stalk belongs to the tuft at its
	# base. Check the proposals before unrelated groups compete for space.
	var meadow = Rect2i(42, 40, 16, 16)
	world.climate_offset = WorldGeography.cell_at(0, 61) - meadow.get_center()
	var floor = IslandDetails.new(world, IslandGround.new(world, Vector2i.ONE), visuals)
	var stalks = 0
	for y in range(43, 53):
		for x in range(45, 55):
			var site = Vector2i(x, y)
			var patch: Array[Dictionary] = []
			floor._group(site, IslandDetails.MEADOW[0], site, "meadow", meadow, patch)
			for item in patch:
				if item.kind != "seed-heads": continue
				stalks += 1
				if item.cell.distance_squared_to(site) > 2: return false
				if not patch.any(func(base): return base.kind == "short-grass" and base.cell == site): return false
	return stalks > 0

func _check_tropical_ground(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32, 99)
	world.climate_enabled = true
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	var bed = Vector2i(20,16)
	world.set_cell(23,16,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
	for y in range(7,26):
		world.set_cell(10,y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.WATER)
		chunk.water_bodies[y * 32 + 10] = WorldTypes.WaterBody.POND
	for latitude in [8, -8, 45, 77]:
		world.climate_offset = WorldGeography.cell_at(0, latitude) - bed
		var plants = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
		var warm = abs(latitude) == 8
		if plants.eligible(Vector2i(12,16), "taro") != warm or plants.eligible(bed, "taro"): return false
		if plants.eligible(bed, "pineapple") != warm or plants.eligible(Vector2i(14,16), "pineapple"): return false
		if plants.eligible(Vector2i(23,16), "pineapple") or plants.eligible(bed, "coconut-husks"): return false
		if plants.eligible(bed, "hibiscus") != warm: return false
	return true

func _check_rainforest_margin(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32, 99)
	world.climate_enabled = true
	world.climate_offset = WorldGeography.cell_at(0, 8) - Vector2i(16, 16)
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	for y in [8, 14, 20, 26]:
		world.set_cell(14, y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		world.set_cell(18, y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var floor = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
	for y in range(32):
		for x in range(32):
			floor.field.crowns[floor.field._index(Vector2i(x, y))] = 3.0 if x < 16 else 1.0
	var lit_seedlings = 0
	var shaded_moss = 0
	for x in [15, 16]:
		for y in range(7, 25):
			var center = Vector2i(x, y)
			var items: Array[Dictionary] = []
			floor._group(center, IslandDetails.FOREST[0], center, "woodland", Rect2i(0, 0, 32, 32), items)
			for item in items:
				if x == 15 and item.cell.x >= 16:
					if item.kind == "tropical-fern": return false
					lit_seedlings += int(item.kind == "broadleaf-seedling")
				elif x == 16 and item.cell.x < 16:
					if item.kind in ["broadleaf-seedling", "ginger"]: return false
					shaded_moss += int(item.kind == "moss-patch")
	if lit_seedlings == 0 or shaded_moss == 0: return false
	var clearing = Vector2i(16,16)
	var index = floor.field._index(clearing)
	floor.field.crowns[index] = 0.2
	floor.field.pools[index] = 8
	if floor.plant_for_site(clearing, "fern", IslandDetails.RAINFOREST_GAP) != "flowering-shrub": return false
	if floor.plant_for_site(clearing, "tropical-fern", IslandDetails.RAINFOREST_GAP) != "broadleaf-weed": return false
	floor.field.crowns[index] = 0.0
	if floor.plant_for_site(clearing, "fern", IslandDetails.RAINFOREST_GAP) != "wildflowers": return false
	if floor.plant_for_site(clearing, "tropical-fern", IslandDetails.RAINFOREST_GAP) != "short-grass": return false
	floor.field.pools[index] = 2
	if floor.plant_for_site(clearing, "fern", IslandDetails.RAINFOREST_GAP) != "fern": return false
	if floor.plant_for_site(Vector2i(15,16), "fern", IslandDetails.RAINFOREST_GAP) != "fern": return false
	# Each registered flowering plant must be reachable by the actual spawn sampler.
	for kind in ["ginger", "wildflowers", "strawflower"]:
		var preset: Dictionary = visuals.mesh_objects.presets["detail:" + kind]
		var blooms = {}
		for y in range(32):
			for x in range(32):
				var choice = MeshObjectBuilder.variant_for(preset, Vector2i(x, y), world.world_seed)
				blooms[choice.art] = true
		if blooms.size() != preset.variants.size(): return false
	return true

func _check_upper_beach(visuals: TileVisuals) -> bool:
	var coast = WorldData.new(32,99)
	coast.climate_enabled = true
	var chunk = WorldChunkData.new()
	coast.chunks[Vector2i.ZERO] = chunk
	var site = Vector2i(16,16)
	for y in range(32):
		for x in range(32):
			var tile = WorldTypes.Tile.WATER if x < 14 else (WorldTypes.Tile.SAND if x <= 16 else WorldTypes.Tile.LAND)
			chunk.terrain[y*32+x] = tile
			chunk.water_bodies[y*32+x] = WorldTypes.WaterBody.OCEAN
	for climate in [[8.0,"beach-vine"],[25.0,"beach-vine"],[45.0,"sea-thrift"],[-61.0,"sea-thrift"],[77.0,""]]:
		coast.climate_offset = WorldGeography.cell_at(0.0,climate[0]) - site
		var habitat = IslandDetails.new(coast,IslandGround.new(coast,Vector2i.ZERO),visuals)
		var plants: Array[Dictionary] = []
		# Neither the wet lip nor a bare stretch of sand is a seed site.
		habitat._upper_beach(site + Vector2i.LEFT, 4096, plants)
		if not plants.is_empty() or habitat.eligible(site + Vector2i.LEFT*2, "dune-grass"): return false
		habitat._upper_beach(site, 4096, plants)
		if climate[1] == "":
			if not plants.is_empty(): return false
			continue
		if plants.size() != 3 or plants[0].kind != "dune-grass" or plants[1].kind != climate[1]: return false
		for plant in plants:
			if plant.group != site or plant.cell.x < site.x or not habitat.eligible(plant.cell, plant.kind): return false
	# Freshwater banks grow their own reeds instead.
	coast.climate_offset = WorldGeography.cell_at(0.0,45.0) - site
	chunk.water_bodies.fill(WorldTypes.WaterBody.POND)
	return not IslandDetails.new(coast,IslandGround.new(coast,Vector2i.ZERO),visuals).eligible(site,"dune-grass")

func _check_tidal_seedlings(visuals: TileVisuals) -> bool:
	var site = Vector2i(16,16)
	var coast = WorldData.new(32,99)
	coast.climate_enabled = true
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	coast.chunks[Vector2i.ZERO] = chunk
	var neighbour = site + Vector2i(2,0)
	coast.set_cell(neighbour.x,neighbour.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.WATER)
	for scenario in [
		[WorldTypes.Tile.MUD, WorldTypes.WaterBody.OCEAN, 8.0, true],
		[WorldTypes.Tile.MUD, WorldTypes.WaterBody.POND, 8.0, false],
		[WorldTypes.Tile.SAND, WorldTypes.WaterBody.OCEAN, 8.0, false],
		[WorldTypes.Tile.MUD, WorldTypes.WaterBody.OCEAN, 77.0, false]]:
		coast.set_cell(site.x,site.y,WorldTypes.Layer.TERRAIN,scenario[0])
		chunk.water_bodies[neighbour.y*32+neighbour.x] = scenario[1]
		coast.climate_offset = WorldGeography.cell_at(0.0,scenario[2]) - site
		var habitat = IslandDetails.new(coast,IslandGround.new(coast,Vector2i.ZERO),visuals)
		for kind in ["mangrove-seedling", "sea-purslane"]:
			if habitat.eligible(site,kind) != scenario[3]: return false
	coast.climate_offset = WorldGeography.cell_at(0.0,8.0) - site
	for offset in range(3):
		var mud = site + Vector2i.DOWN * offset
		var water = neighbour + Vector2i.DOWN * offset
		coast.set_cell(mud.x,mud.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.MUD)
		coast.set_cell(water.x,water.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.WATER)
		chunk.water_bodies[water.y*32+water.x] = WorldTypes.WaterBody.OCEAN
	var shore = IslandDetails.new(coast,IslandGround.new(coast,Vector2i.ZERO),visuals)
	var cuttings: Array[Dictionary] = []
	shore._tidal_runner(site, 256, cuttings)
	if cuttings.size() != 2: return false
	for index in range(2):
		var cutting = cuttings[index]
		if cutting.cell != site + Vector2i.DOWN * (index + 1) or cutting.group != site: return false
	# A bare sand strip severs the runner's path to the second mud cell.
	coast.set_cell(site.x,site.y+1,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.SAND)
	shore = IslandDetails.new(coast,IslandGround.new(coast,Vector2i.ZERO),visuals)
	cuttings.clear()
	shore._tidal_runner(site, 256, cuttings)
	return cuttings.is_empty()

func _check_bilberry_cover(visuals: TileVisuals) -> bool:
	var site = Vector2i(16,16)
	var woodland = WorldData.new(32,99)
	woodland.climate_enabled = true
	woodland.climate_offset = WorldGeography.cell_at(0.0,61.0) - site
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	woodland.chunks[Vector2i.ZERO] = chunk
	for roots in range(3):
		var habitat = IslandDetails.new(woodland,IslandGround.new(woodland,Vector2i.ZERO),visuals)
		if habitat.eligible(site,"bilberry") != (roots == 1): return false
		if habitat.plant_for_site(site, "berry-bush") != ["heath", "bilberry", "fern"][roots]: return false
		if habitat.eligible(site, "berry-bush"): return false
		if roots == 1:
			var patch: Array[Dictionary] = []
			# Sample several possible patch centres around this tree. Some
			# receive fruiting stems, others receive only moss and litter.
			for y in range(-2, 3):
				for x in range(-2, 3):
					var center = site + Vector2i(x, y)
					habitat._group(center, IslandDetails.FOREST[0], Vector2i.ZERO, "woodland", Rect2i(0, 0, 32, 32), patch)
			if not patch.any(func(item): return item.kind == "bilberry" and item.get("groundcover", false)): return false
		if roots < 2:
			var offset = 1 if roots == 0 else -1
			woodland.set_cell(site.x+offset,site.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	return true

func _check_flowering_glades(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32,99)
	world.climate_enabled = true
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	var center = Vector2i(16,16)
	world.climate_offset = WorldGeography.cell_at(-40,25) - center
	var floor = IslandDetails.new(world,IslandGround.new(world,Vector2i.ZERO),visuals)
	var patch: Array[Dictionary] = []
	for y in range(6,26):
		for x in range(6,26):
			var site = Vector2i(x,y)
			if floor._understory(site,"meadow") == IslandDetails.FLOWERING_GRASSLAND:
				floor._group(site,IslandDetails.MEADOW[0],site,"meadow",Rect2i(0,0,32,32),patch)
	if not patch.any(func(item): return item.kind == "strawflower" and item.get("groundcover",false)): return false
	var bloom: Dictionary = patch.filter(func(item): return item.kind == "strawflower")[0]
	if floor.plant_for_site(bloom.cell, "wildflowers") != "strawflower": return false
	if floor.plant_for_site(bloom.cell, "clover") != "dry-grass": return false
	if floor.plant_for_site(bloom.cell, "leafy-bush") != "dry-sage": return false
	if not floor.eligible(bloom.cell, "aloe"): return false
	var i = floor.field._index(bloom.cell)
	floor.field.pools[i] = 2
	if floor.eligible(bloom.cell, "aloe"): return false
	if floor.plant_for_site(bloom.cell, "leafy-bush") != "leafy-bush": return false
	world.set_cell(bloom.cell.x+1,bloom.cell.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	floor = IslandDetails.new(world,IslandGround.new(world,Vector2i.ZERO),visuals)
	if floor.eligible(bloom.cell,"strawflower"): return false
	world.climate_offset = WorldGeography.cell_at(0,25) - center
	return not IslandDetails.kind_allowed(world,center,"strawflower") and not IslandDetails.kind_allowed(world,center,"aloe")

func _check_dry_hollow(visuals: TileVisuals) -> bool:
	# A damp-looking fen can extend well beyond its water. Place the
	# freshwater margin across a chunk seam inside an otherwise dry swale.
	var world = WorldData.new(96, 99)
	world.climate_enabled = true
	world.climate_offset = WorldGeography.cell_at(-40, 25) - Vector2i(32, 48)
	for y in 3:
		for x in 3:
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	for y in range(32, 64):
		world.set_cell(31, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WATER)
		world.chunks[Vector2i(0, 1)].water_bodies[(y - 32) * 32 + 31] = WorldTypes.WaterBody.POND
	var inland = 0
	var banks = 0
	for owner in [Vector2i(0, 1), Vector2i(1, 1)]:
		var snapshot = world.capture_region(owner)
		var field = IslandGround.new(snapshot, owner)
		field._kinds.fill(IslandGround.Kind.WET)
		field._districts.resize(field._kinds.size())
		field._districts.fill(TerrainHabitat.District.FEN)
		for item in WoodlandDetails.build(snapshot, owner, visuals, field):
			if WorldData.chunk_at(item.cell) != owner: continue
			var distance = field.pools[field._index(item.cell)]
			if item.kind == "reeds":
				if distance > 3: return false
				banks += 1
			if item.get("habitat", "") != "swale" or distance <= 9: continue
			if item.kind not in IslandDetails.DRY_SWALE: return false
			inland += 1
	return banks > 0 and inland > 0

func _check_dry_tree_litter(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32, 99)
	world.climate_enabled = true
	world.climate_offset = WorldGeography.cell_at(-40, 25) - Vector2i(16, 16)
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	var roots = {}
	for y in range(8, 24):
		for x in range(8, 24):
			var cell = Vector2i(x, y)
			roots[WorldClimate.tree_species(world, cell)] = cell
	for cell: Vector2i in roots.values():
		world.set_cell(cell.x, cell.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var habitat = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
	var shore = Vector2i(16,16)
	if habitat._understory(shore, "backshore") != IslandDetails.DRY_BACKSHORE: return false
	if habitat._understory(shore, "wetland") == IslandDetails.DRY_BACKSHORE: return false
	for species in ["acacia", "acacia-young", "juniper"]:
		if not roots.has(species): return false
		if habitat.plant_for_site(roots[species], "berry-bush") != "dry-sage": return false
		var families = habitat._understory(roots[species], "tree-foot")
		if families.any(func(family): return "acacia-pods" in family) != (species == "acacia"): return false
		if families.any(func(family): return "juniper-sprig" in family) != (species == "juniper"): return false
	# The same latitude can have a wet coast.
	world.climate_offset = WorldGeography.cell_at(0, 25) - shore
	habitat = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
	return habitat._understory(shore, "backshore") == IslandDetails.RAINFOREST_GAP

func _check_tundra_pockets(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32, 99)
	world.climate_enabled = true
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	var area := Rect2i(0, 0, 32, 32)
	for latitude in [77, -77]:
		world.climate_offset = WorldGeography.cell_at(0, latitude) - Vector2i(16, 16)
		var plants = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
		var directions := {}
		for y in range(8, 24, 3):
			for x in range(8, 24, 3):
				var site := Vector2i(x, y)
				if plants._understory(site,"bedrock-edge") != IslandDetails.TUNDRA_ROCK: continue
				var patch: Array[Dictionary] = []
				plants._group(site, IslandDetails.STONY[0], site, "bedrock-edge", area, patch)
				for item in patch:
					var step: Vector2i = item.cell - site
					if absi(step.x) > 1 or absi(step.y) > 1: return false
					if step != Vector2i.ZERO: directions[step] = true
		if directions.size() < 6 or not _check_polar_drifts(plants, area): return false
	return true

func _check_polar_drifts(plants: IslandDetails, area: Rect2i) -> bool:
	# Compare the same slope on exposed rock and deeper soil, then
	# flood the hollow. Low heath should give way to water-loving plants.
	var field = plants.field
	field._districts.resize(field._kinds.size())
	for habitat in [TerrainHabitat.District.DOWNS, TerrainHabitat.District.FEN]:
		field._districts.fill(habitat)
		var fen = habitat == TerrainHabitat.District.FEN
		for exposed in [true, false]:
			field._geology.fill(1.0 if exposed else 0.0)
			field.pools.fill(4 if fen and not exposed else 255)
			var kinds = {}
			for y in range(6, 26, 2):
				for x in range(6, 26, 2):
					var p = Vector2i(x, y)
					var patch: Array[Dictionary] = []
					plants._drift(p, field._index(p), 31 << 21, p, area, patch)
					for item in patch: kinds[item.kind] = true
			if fen:
				if kinds.has("cloudberry") == exposed or kinds.has("saxifrage") != exposed: return false
			elif kinds.has("lichen-rock") != exposed or not kinds.has("bearberry"): return false
	return true

func _check_sedge_bank(visuals: TileVisuals) -> bool:
	var world = WorldData.new(32, 99)
	world.climate_enabled = true
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	world.chunks[Vector2i.ZERO] = chunk
	var shore = Vector2i(14, 16)
	for y in range(6, 26):
		world.set_cell(13, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WATER)
		chunk.water_bodies[y * 32 + 13] = WorldTypes.WaterBody.POND
	for latitude in [61, -77, 45]:
		world.climate_offset = WorldGeography.cell_at(0, latitude) - shore
		var plants = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
		if plants.eligible(shore, "cottongrass") != (latitude != 45): return false
		if plants.eligible(shore + Vector2i.RIGHT * 2, "cloudberry") != (latitude != 45): return false
		if plants.eligible(shore + Vector2i.RIGHT * 10, "bearberry") != (latitude != 45): return false
		if plants.eligible(shore + Vector2i.RIGHT * 10, "cloudberry") or plants.eligible(shore, "bearberry"): return false
		if plants.eligible(shore + Vector2i.RIGHT * 4, "creeping-willow") != (latitude == -77): return false
		if plants.eligible(shore, "creeping-willow") or plants.eligible(shore + Vector2i.RIGHT * 13, "creeping-willow"): return false
		if plants.eligible(shore + Vector2i.RIGHT * 5, "cottongrass"): return false
		if plants.eligible(shore + Vector2i.LEFT, "cottongrass"): return false
		var pairs = 0
		for y in range(8,24):
			for x in range(14,17):
				var fringe: Array[Dictionary] = []
				var p = Vector2i(x,y)
				plants._pond_bank(p, WorldTypes.coordinate_hash(x,y,99), fringe)
				if fringe.is_empty(): continue
				if fringe.front().cell != p or fringe.front().kind == "moss-patch": return false
				if fringe.size() == 2: pairs += 1
				for item in fringe:
					if p.distance_squared_to(item.cell) > 2 or not plants.eligible(item.cell,item.kind): return false
					if plants.field.pools[plants.field._index(item.cell)] > 4: return false
		if pairs == 0: return false
		if latitude == 45: continue
		var patch: Array[Dictionary] = []
		plants._group(shore, IslandDetails.WET[0], shore, "wetland", Rect2i(0, 0, 32, 32), patch)
		if not patch.any(func(item): return item.kind == "cottongrass"): return false
	world.climate_offset = WorldGeography.cell_at(0, 77) - shore
	chunk.water_bodies.fill(WorldTypes.WaterBody.OCEAN)
	var beach = IslandDetails.new(world, IslandGround.new(world, Vector2i.ZERO), visuals)
	return not beach.eligible(shore, "cottongrass") and not beach.eligible(shore + Vector2i.RIGHT * 4, "creeping-willow")

func _check_local_shapes(fern: Dictionary) -> bool:
	# Equal weights expose the four quarters of the selector directly.
	var shapes = {"variants":[{"id":0},{"id":1},{"id":2},{"id":3}],
		"distribution":PackedFloat32Array([0.25,0.5,0.75,1.0])}
	for seed_value in [0,37,99,451]:
		var open_fronds = 0
		for corner in [Vector2i.ZERO,Vector2i(2,0),Vector2i(0,2),Vector2i(2,2)]:
			var seen = {}
			for offset in [Vector2i.ZERO,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.ONE]:
				var cell = corner + offset
				seen[MeshObjectBuilder.variant_for(shapes,cell,seed_value).id] = true
				open_fronds += int(MeshObjectBuilder.variant_for(fern,cell,seed_value).art == "detail:fern-1")
			if seen.size() != 4: return false
		if open_fronds != 2: return false
	return true

func _check_herb_ranks() -> bool:
	# Eight equally weighted shapes should all occur twice per 4×4, and
	# remain distinct even where a tuft crosses into the next block.
	var sample = {"variants": [], "distribution": PackedFloat32Array()}
	for i in 8:
		sample.variants.append({"id": i})
		sample.distribution.append((i + 1) / 8.0)
	for start in [Vector2i.ZERO, Vector2i(-16,-32), Vector2i(32,48)]:
		var garden = {}
		for y in 16:
			for x in 16:
				var cell = start + Vector2i(x,y)
				var id: int = MeshObjectBuilder.variant_for(sample,cell,99).id
				for direction in [Vector2i.LEFT,Vector2i.UP,Vector2i(-1,-1),Vector2i(1,-1)]:
					if garden.get(cell + direction,-1) == id: return false
				garden[cell] = id
				if x % 4 == 3 and y % 4 == 3:
					var counts = [0,0,0,0,0,0,0,0]
					for i in 16: counts[garden[cell - Vector2i(i%4,i/4)]] += 1
					if counts.min() != 2: return false
	return true

func _check_grove_ranks() -> bool:
	# Equal weights expose all sixteen slots, including roots on the far
	# side of signed chunk boundaries. Adjacent blocks must not stamp copies.
	var sample = {"variants": [], "distribution": PackedFloat32Array(), "variant_spacing": 1}
	for i in 16:
		sample.variants.append({"id": i})
		sample.distribution.append((i + 1) / 16.0)
	var distinct = {}
	for seed_value in [0, 37, 99, 451]:
		for corner in [Vector2i(-32,-32), Vector2i(-4,-4), Vector2i.ZERO, Vector2i(28,28), Vector2i(32,32)]:
			var order: Array[int] = []
			for i in 16:
				var cell = corner + Vector2i(i % 4, i >> 2)
				var rank: int = MeshObjectBuilder.variant_for(sample, cell, seed_value).id
				if rank in order: return false
				order.append(rank)
			distinct[order] = true
	# Four adjacent dense patches must subdivide the ranks. A repeated
	# diagonal can pass the four-by-four test but reuse the same quarter.
	var dense = {"variants": [], "distribution": PackedFloat32Array(), "variant_spacing": 1}
	for i in 64:
		dense.variants.append({"id": i})
		dense.distribution.append((i + 1) / 64.0)
	for origin in [Vector2i(-32, 8),Vector2i.ZERO,Vector2i(8,-8),Vector2i(32,40)]:
		var used = {}
		for i in 64:
			var cell = origin + Vector2i(i % 8, i >> 3)
			var id: int = MeshObjectBuilder.variant_for(dense,cell,99).id
			if used.has(id): return false
			used[id] = true
	# The corners of an open stand cell can both fit a trunk. They must
	# sample different portions of its four-rank lane on either side of zero.
	for spacing in [2, 3, 4, 8]:
		sample.variant_spacing = spacing
		for anchor in [Vector2i(-8, 0), Vector2i.ZERO, Vector2i(32, 48)]:
			var span = (spacing - 1) >> 1
			var a = anchor - Vector2i.ONE * span
			var b = a + Vector2i.ONE * (spacing - 1)
			for seed_value in [0, 37, 99, 451]:
				var first = MeshObjectBuilder.variant_for(sample, a, seed_value)
				var last = MeshObjectBuilder.variant_for(sample, b, seed_value)
				if first.id == last.id: return false
	return distinct.size() >= 12

func _check_rainforest_layers(library: MeshObjectLibrary) -> bool:
	var sizes := {}
	for entry in library.lightloom_entries: sizes[entry.bundle.id] = entry.bundle.native_size.y
	for family: String in ["biome:tropical-subcanopy", "biome:palm"]:
		var previous := 0
		for layer: String in [":low", ":mid", ":tall"]:
			var group: Dictionary = library.presets[family + layer]
			var tallest := 0
			for drawing in group.variants:
				if drawing not in library.presets[family].variants or sizes[drawing.art] <= previous: return false
				tallest = maxi(tallest, sizes[drawing.art])
			if tallest == 0: return false
			previous = tallest
			# Horizontal, vertical and diagonal neighbours in a dense patch.
			var seen := {}
			for y in 16:
				for x in 16:
					var p := Vector2i(x, y)
					var art: String = MeshObjectBuilder.variant_for(group, p, 99).art
					for d: Vector2i in [Vector2i.LEFT, Vector2i.UP, Vector2i(-1,-1), Vector2i(1,-1)]:
						if seen.get(p + d, "") == art: return false
					seen[p] = art
	var layers := {}
	var wrap := Vector2i(WorldGeography.CIRCUMFERENCE, 0)
	for y in range(-16, 16):
		for x in range(-16, 16):
			var p := Vector2i(wrap.x / 2 + x, y)
			var layer := TileVisuals._rainforest_layer(p, 99)
			if TileVisuals._rainforest_layer(p - wrap, 99) != layer: return false
			layers[layer] = true
			if layer == ":low": continue
			for d: Vector2i in [Vector2i.LEFT, Vector2i.UP]:
				if TileVisuals._rainforest_layer(p + d, 99) != ":low": return false
			if layer == ":tall":
				for dy in range(-2, 3):
					for dx in range(-2, 3):
						if (dx != 0 or dy != 0) and TileVisuals._rainforest_layer(p + Vector2i(dx, dy), 99) == layer: return false
	return layers.size() == 3

func _check_rainforest_stands(presets: Dictionary) -> bool:
	# The two selections share artwork but have different weights. A
	# diagonal ridge exposes repeat patterns hidden by homogeneous tests.
	var full: Dictionary = presets["biome:tropical-subcanopy"]
	var low: Dictionary = presets["hill:biome:tropical-subcanopy"]
	var pairs := 0
	var identical := 0
	for origin in [Vector2i(-16,-16), Vector2i(WorldGeography.CIRCUMFERENCE / 2 - 16, 32)]:
		var seen := {}
		for y in 32:
			for x in 32:
				var cell: Vector2i = origin + Vector2i(x,y)
				var family := low if ((x - 2 * y) & 15) < 7 else full
				var art: String = MeshObjectBuilder.variant_for(family, cell, 41).art
				for offset in [Vector2i.LEFT,Vector2i.UP,Vector2i(-1,-1),Vector2i(1,-1)]:
					if seen.has(cell + offset):
						pairs += 1
						if seen[cell + offset] == art: identical += 1
				seen[cell] = art
	return identical * 80 < pairs

func _check_palm_stands(preset: Dictionary) -> bool:
	# Wet hollows can be much denser than a two-cell planting.
	for corner in [Vector2i(-16,-16), Vector2i.ZERO, Vector2i(16,32)]:
		for seed_value in [0, 37, 99, 451]:
			var drawn = {}
			var planting = {}
			for y in 8:
				for x in 8:
					var p = corner + Vector2i(x, y)
					var art = MeshObjectBuilder.variant_for(preset, p, seed_value).art
					for other: Vector2i in drawn:
						if p.distance_squared_to(other) <= 9 and drawn[other] == art: return false
					drawn[p] = art
					if x % 2 == 0 and y % 2 == 0: planting[art] = true
			if planting.size() != preset.variants.size(): return false
	return true

func _check_woodland_mix(preset: Dictionary, spacing: int) -> bool:
	if preset.variant_spacing != spacing: return false
	for seed_value in [0, 37, 99, 451]:
		var first = 0
		for y in range(4):
			for x in range(4):
				var root_cell = Vector2i(x - 8, y + 4) * spacing
				var drawing = MeshObjectBuilder.variant_for(preset, root_cell, seed_value)
				var wrapped = root_cell + Vector2i.RIGHT * WorldGeography.CIRCUMFERENCE
				if MeshObjectBuilder.variant_for(preset, wrapped, seed_value).art != drawing.art: return false
				first += int(drawing.art == preset.variants[0].art)
		if absf(first - 16.0 * preset.distribution[0]) > 1.0: return false
	return true
