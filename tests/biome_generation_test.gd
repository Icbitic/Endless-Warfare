extends SceneTree

var failures = 0
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("BIOME_GENERATION: "+message)

func _initialize() -> void:
	_check_rainforest_mix()
	var results = []
	for latitude in WorldClimate.REGION_LATITUDES:
		var started = Time.get_ticks_msec()
		var feature = IslandFixture.survey(latitude, 0.0, true)
		var world: WorldData = feature.world
		var climate = WorldClimate.normals(Vector2.ONE*world.map_size*0.5+Vector2(world.climate_offset),world.climate_seed)
		var counts = {"trees":0,"dead_trees":0,"bushes":0,"mud":0,"ground":0}
		var species = {}
		var mature_roots: Array[Vector2i] = []
		for owner: Vector2i in world.chunks:
			var chunk: WorldChunkData = world.chunks[owner]
			counts.mud += chunk.terrain.count(WorldTypes.Tile.MUD)
			counts.ground += chunk.terrain.count(WorldTypes.Tile.LAND) + chunk.terrain.count(WorldTypes.Tile.MUD)
			for local: Vector3i in chunk.objects:
				var tile: int = chunk.objects[local]
				if tile == WorldTypes.Tile.TREE:
					counts.trees += 1
					var kind = WorldClimate.tree_species(world,owner*32+Vector2i(local.x,local.y))
					species[kind] = species.get(kind,0)+1
					if kind in ["tropical","mangrove"]: mature_roots.append(owner*32+Vector2i(local.x,local.y))
				elif tile == WorldTypes.Tile.DEAD_TREE: counts.dead_trees += 1
				elif tile == WorldTypes.Tile.BUSH: counts.bushes += 1
		check(climate.region == WorldClimate.region_at(latitude),"correct latitude region")
		check(world.climate_seed == 99 and world.climate_enabled,"global climate seed and geographic fixture")
		if climate.region == WorldClimate.Region.EQUATORIAL:
			check(species.has("tropical") and species.has("palm") and species.has("tropical-round") and species.has("tropical-small") and species.has("tropical-small-wide"),"rainforest mixes mature crowns, smaller broadleaf variants and palms")
			check(species.tropical < counts.trees*0.25,"mature tropical crowns are a sparse minority")
			check(counts.trees > counts.ground*0.24,"short stems fill the space between tropical canopy trees")
			for i in range(mature_roots.size()):
				for j in range(i): check(mature_roots[i].distance_squared_to(mature_roots[j]) >= 100,"mature crowns have room between them")
		elif climate.region == WorldClimate.Region.SUBTROPICAL:
			check(species.has("acacia") or species.has("tropical"),"subtropical woodland responds to rainfall")
		elif climate.region == WorldClimate.Region.TEMPERATE:
			check(species.keys() == ["grove"],"original temperate Grove selection")
		elif climate.region == WorldClimate.Region.COLD:
			check(species.has("spruce") and species.has("spruce-young") and species.size() == 2,"sheltered cold woodland mixes young and mature spruce")
		else:
			check(counts.trees == 0 and counts.dead_trees == 0 and counts.bushes == 0,"polar islands are treeless and lack tall bushes")
		var snapshot = world.capture_region(Vector2i(5,6))
		check(snapshot.climate_seed == world.climate_seed and snapshot.climate_offset == world.climate_offset,"worker retains global climate coordinates")
		results.append({"region":climate.region_name,"latitude":latitude,"counts":counts,"species":species,
			"woodland_cover":_woodland_cover(world),"generation_msec":Time.get_ticks_msec()-started})
	# Rainforest should read as forest across the island, rather than a few
	# isolated large sprites giving a misleading projected canopy total.
	check(results[0].counts.trees > results[2].counts.trees*1.30,"wet equatorial islands establish denser mixed woodland than temperate islands")
	check(results[0].woodland_cover < 0.965,"rainforest openings expose ground between dense stands")
	check(results[0].woodland_cover > 0.65,"wet tropical forest occupies most non-sandy ground, with room for banks and clearings")
	check(results[1].counts.mud < results[0].counts.mud,"dry subtropical islands drain more readily than rainforest")
	var treeline: WorldData = IslandFixture.survey(68.0, 0.0, true).world
	var treeline_trees = 0
	for chunk: WorldChunkData in treeline.chunks.values(): treeline_trees += chunk.objects.values().count(WorldTypes.Tile.TREE)
	check(treeline_trees < results[3].counts.trees*0.5,"fuller boreal stands still taper into sparse woodland at the climatic treeline")
	var dry_cell = WorldGeography.cell_at(-40.0,25.0)
	check(WorldClimate.species(dry_cell,99) in ["acacia","acacia-young","juniper"],"dry subtropical longitude selects dry woodland species")
	for hemisphere in [-1.0,1.0]:
		var conifers = []
		for latitude in [54.0,56.0]:
			var first = WorldGeography.cell_at(0.0,latitude*hemisphere)
			var count = 0
			var mixed = {}
			for x in range(1024):
				var cell = first+Vector2i(x,0)
				var kind = WorldClimate.species(cell,99)
				mixed[kind] = true
				count += int(kind in ["spruce","spruce-young"])
				check(kind == WorldClimate.species(cell+Vector2i(WorldGeography.CIRCUMFERENCE,0),99),"mixed woodland keeps the cylindrical seam")
			check(mixed.has("grove") and mixed.has("spruce") and mixed.has("spruce-young"),"the cool fringe has mixed native broadleaf and conifer appearances")
			conifers.append(float(count)/1024.0)
		check(conifers[0] > 0.05 and conifers[0] < 0.35 and conifers[1] > 0.65 and conifers[1] < 0.95,"conifers increase poleward without an abrupt species row")
	_check_temperate()
	# An entire native halo sees one immutable geographical model. Changing
	# the weather or hour cannot alter ecological placement or tree species.
	for latitude in [-77.0,-61.0,-45.0,-25.0,-8.0,8.0,25.0,45.0,61.0,77.0]:
		var cell = WorldGeography.cell_at(0,latitude)
		check(WorldClimate.region_at(latitude) == WorldClimate.region_at(-latitude),"latitude bands work in both hemispheres")
		check(WorldClimate.normals(Vector2(cell),99).region == WorldClimate.region_at(latitude),"geographical coordinate reaches requested region")
		for longitude in range(-180, 180, 3):
			var sample = WorldGeography.cell_at(longitude, latitude)
			check(WorldClimate.tropical_emergent(sample, 99) == (WorldClimate.species(sample, 99) == "tropical"),
				"spacing and rendered crown size agree across humid, dry and cold regions")
	DirAccess.make_dir_recursive_absolute("res://builds/world-band-20261023/biomes")
	FileAccess.open("res://builds/world-band-20261023/biomes/generation.json",FileAccess.WRITE).store_string(JSON.stringify({"failures":failures,"regions":results},"\t"))
	print("BIOME_GENERATION_RESULT: ","PASS" if failures == 0 else "FAIL","; ",JSON.stringify(results))
	quit(0 if failures == 0 else 1)

func _check_rainforest_mix() -> void:
	for latitude in [8.0, 25.0]:
		var origin = WorldGeography.cell_at(0.0, latitude)
		var kinds = {}
		var pairs = 0
		var repeats = 0
		for y in range(-32, 32):
			for x in range(-32, 32):
				var p = origin + Vector2i(x, y)
				var kind = WorldClimate.species(p, 99)
				var roll = WorldTypes.coordinate_hash(p.x, p.y, 99 + 811) / 2147483648.0
				var mature = (roll >= 0.16 and roll < 0.36) if latitude == 8.0 else (roll >= 0.14 and roll < 0.29)
				check((kind == "tropical") == mature, "mature canopy keeps its spacing reservations")
				check(kind == WorldClimate.species(p + Vector2i(WorldGeography.CIRCUMFERENCE, 0), 99), "rainforest mix wraps at the seam")
				kinds[p] = kind
				for other in [p + Vector2i.LEFT, p + Vector2i.UP]:
					if not kinds.has(other) or mature or kinds[other] == "tropical": continue
					pairs += 1
					repeats += int(kinds[other] == kind)
		check(pairs > 4000 and repeats < pairs * 0.18, "palms and shorter broadleaves alternate within dense stands")

func _woodland_cover(world: WorldData) -> float:
	# Independent coarse footprint measure: ground within four cells of a
	# live trunk. It measures stand extent without depending on rendering art.
	var covered = PackedByteArray()
	covered.resize(world.map_size*world.map_size)
	for owner: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[owner].objects:
			if world.chunks[owner].objects[local] != WorldTypes.Tile.TREE: continue
			var root = owner*32+Vector2i(local.x,local.y)
			for dy in range(-4,5):
				for dx in range(-4,5):
					var p = root+Vector2i(dx,dy)
					if dx*dx+dy*dy <= 16 and world.contains(p): covered[p.y*world.map_size+p.x] = 1
	var total = 0
	var woodland = 0
	for owner: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[owner]
		for y in range(32):
			for x in range(32):
				if chunk.terrain[y*32+x] not in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD]: continue
				var p = owner*32+Vector2i(x,y)
				total += 1
				woodland += covered[p.y*world.map_size+p.x]
	return float(woodland)/maxi(total,1)

func _check_temperate() -> void:
	# Reconstruct the temperate recipe independently.
	var settings = TerrainGenerationProfile.new()
	var temperate = IslandFixture.create(99, settings, true)
	var recipe: Dictionary = temperate.recipe
	var profile = settings.copy()
	var original = WorldClimate.normals(Vector2(recipe.bounds.get_center()),99)
	profile.tree_density *= original.forest
	profile.bush_density *= lerpf(0.35,1.0,original.forest)
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, 99, settings)
	var geometry = IslandGeometry.generate(recipe,99,profile,arch)
	geometry.context.climate = WorldClimate.normals(Vector2(recipe.habitat_origin)+Vector2.ONE*recipe.bounds.size.x*0.5,99)
	var rebuilt = WorldData.new(recipe.bounds.size.x,recipe.seed)
	rebuilt.climate_seed = 99
	rebuilt.climate_offset = recipe.habitat_origin
	var report = TerrainDecorationPipeline.new().generate(rebuilt,geometry.context,geometry.heights)
	check(report.tideline == temperate.report.tideline, "the same shore has the same tideline")
	var kernel = TerrainKernel.new()
	for coords in rebuilt.chunks:
		rebuilt.chunks[coords].landform_height = kernel.island_relief(geometry.context.size,coords,geometry.heights)
	check(temperate.world.snapshot() == rebuilt.snapshot(),"temperate terrain, vegetation, paths, floors and roofs remain byte-identical")
