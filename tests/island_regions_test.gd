extends SceneTree

const Art = preload("res://core/world/settlement_art.gd")
const Sites = preload("res://core/generation/discoveries_pass.gd")
const Details = preload("res://core/rendering/settlement_details.gd")
const D = TerrainHabitat.District
const K = IslandGround.Kind
const L = WorldTypes.Layer
const T = WorldTypes.Tile
const SIDE = WorldTypes.CHUNK_SIZE
var failures = 0

func _initialize() -> void: call_deferred("_run")

func check(ok: bool, message: String) -> void:
	if ok: return
	failures += 1
	push_error("ISLAND_REGIONS: " + message)

func _run() -> void:
	var visuals := TileVisuals.new()
	for family in Sites.SCENES.values() + Sites.WORK_GROUPS.values():
		for slot in family:
			for kind in (slot if slot is Array else [slot]):
				var id = Art.exterior_id(kind)
				check(Art.visible(id) and Art.exterior(id) == kind and not Art.indoor(id), "outdoor art " + kind)
				check(visuals.mesh_objects.presets.has("fixture:" + kind), "missing preset " + kind)
	_check_harvest(visuals)
	_check_orchard_corner(visuals)
	_check_stream(visuals)
	_check_terrain_ink(visuals)
	_check_composition(IslandFixture.create_biome(99,45).world,visuals)
	_check_stands(visuals.mesh_objects.presets["woodland:tree"])
	var shapes = {}
	var sites := 0
	for sample in [[18,8,0], [18,26,-30], [99,45,0], [36,61,0], [22,76,0]]:
		var seed_value: int = sample[0]
		var first = IslandFixture.create_biome(seed_value, sample[1], sample[2], null, false)
		var world: WorldData = first.world
		var placements: Array = first.report.discoveries
		check(placements.size() > 1, "large island has multiple distinct stops")
		var second = IslandFixture.create_biome(seed_value, sample[1], sample[2], null, false)
		check(placements == second.report.discoveries, "sites are stable on return")
		var types = _check_land(world)
		shapes[hash(types)] = true
		var visited: Array[Vector2i] = []
		for place in placements:
			for other in visited:
				check(other.distance_squared_to(place.cell) >= Sites.PACE*Sites.PACE, "lookouts do not crowd each other")
			visited.append(place.cell)
			check(place.items[0].cell == place.cell, "root is present")
			for item in place.items: _check_item(world, item)
		sites += placements.size()
	check(shapes.size() == 5, "one island outline supports different walks")
	var quiet := TerrainGenerationProfile.new()
	quiet.ruin_density = 0.0
	var wild = IslandFixture.create_biome(18,8,0,quiet,false)
	check(wild.report.ruins.is_empty() and wild.report.discoveries.all(func(p):return p.journey.is_empty()),
		"unsettled terrain keeps natural landmarks")
	check(wild.heights == IslandFixture.create_biome(18,8,0,null,false).heights,
		"regional landmarks do not displace the inland water survey")
	print("ISLAND_REGIONS_RESULT: %s climates=%d stops=%d failures=%d" % [
		"PASS" if not failures else "FAIL", shapes.size(), sites, failures])
	quit(int(failures != 0))

func _check_harvest(visuals: TileVisuals) -> void:
	# A dry grove with no fruit tree previously got a free-standing ladder.
	for row in [[24, 25, -30, 1, false], [18, 25, 0, 12, true], [99, 8, 0, 10, true]]:
		var profile := TerrainGenerationProfile.new()
		var chart := ArchipelagoAtlas.archipelago(Vector2i.ZERO, row[0], profile)
		var recipe: Dictionary = chart.islands[row[3]].duplicate(true)
		recipe.habitat_origin = WorldGeography.cell_at(row[2], row[1]) - Vector2i.ONE * (recipe.bounds.size.x / 2)
		var island := OceanTerrain.generate_island(recipe, row[0], profile, ContentCatalog.built_in(), chart)
		var world: WorldData = island.world
		world.climate_enabled = true
		var harvest := false
		for stop in island.report.discoveries:
			if not Sites.WORK_GROUPS.has(stop.kind): continue
			for item in stop.items: _check_item(world, item)
			if stop.kind != "orchard": continue
			harvest = true
			var p: Vector2i = stop.cell
			check(world.get_cell(p.x, p.y - 1, L.PLANT) == T.TREE, "ladder rests on an existing tree")
			check(visuals.mesh_preset(T.TREE, world, p + Vector2i.UP) == "orchard:tree", "a ripe crown supports the ladder")
			check(stop.items.size() >= 2 and stop.items[1].kind == "basket" and
				p.distance_squared_to(stop.items[1].cell) == 2, "basket within reach")
		check(harvest == row[4], "harvesting requires a suitable tree")

func _check_orchard_corner(visuals: TileVisuals) -> void:
	# The trunk, ladder foot and basket occupy three separate chunks.
	var world := WorldData.new(SIDE * 3, 41)
	var tree := Vector2i.ONE * (SIDE - 1)
	world.set_cell(tree.x, tree.y, L.PLANT, T.TREE)
	world.climate_enabled = true
	world.climate_offset = WorldGeography.cell_at(0, 8) - tree
	for i in SIDE:
		if WorldClimate.tree_species(world, tree).begins_with("tropical"): break
		world.climate_offset.x += 1
	var wild := visuals.mesh_preset(T.TREE, world, tree)
	var foot := WorldChunkData.new()
	world.chunks[Vector2i.DOWN] = foot
	foot.decorate(SIDE - 1, Art.Finish.NONE, Art.exterior_id("ladder"))
	var basket := WorldChunkData.new()
	world.chunks[Vector2i.ONE] = basket
	basket.decorate(SIDE, Art.Finish.NONE, Art.exterior_id("basket"))
	var source := {}
	for coord in world.chunks:
		var chunk: WorldChunkData = world.chunks[coord]
		source[coord] = {"terrain":chunk.terrain, "objects":chunk.objects, "settlement":chunk.settlement}
	var job := OverviewMapJob.new()
	job.climate = true
	job.climate_seed = world.climate_seed
	job.tree_families = visuals.mesh_objects.presets
	var roots := {}
	job._collect_roots(source, Vector2i.ZERO, roots, Rect2i(0,0,SIDE*3,SIDE*3), world.climate_offset)
	var preset := visuals.mesh_preset(T.TREE, world, tree)
	check(preset == "orchard:tree" and wild.begins_with("biome:tropical"), "ladder crosses a chunk edge")
	var choices: Dictionary = job.tree_families[preset]
	check(is_same(roots[tree], choices), "chart and walk use the same ripe tree")
	check(choices.variants.size() == 3, "orchard contains three fruiting crowns")
	for drawing in choices.variants:
		check(drawing in job.tree_families["biome:tropical-subcanopy"].variants and
			drawing.art in ["biome:tropical-cacao","biome:tropical-kumquat","biome:tropical-citrus"], "native ripe drawing")
	world.climate_enabled = false
	check(visuals.mesh_preset(T.TREE, world, tree) == "woodland:tree", "keep local conifers")
	world.climate_enabled = true
	foot.decorate(SIDE - 1, Art.Finish.TIMBER, Art.exterior_id("ladder"))
	check(visuals.mesh_preset(T.TREE, world, tree) == wild, "village ladder keeps the original crown")
	foot.decorate(SIDE - 1, Art.Finish.NONE, 0)
	check(visuals.mesh_preset(T.TREE, world, tree) == wild, "basket alone keeps the original crown")

func _check_composition(world: WorldData, visuals: TileVisuals) -> void:
	# Compare roots in the inner four cells across each shared seam, including
	# the horizontal offset used to keep low plants in one loose drift.
	var views = {}
	var rocks := 0
	var logs := 0
	for coords in world.chunks:
		if not world.chunks[coords].terrain.has(T.LAND): continue
		var ground := IslandGround.new(world,coords)
		var records := {}
		var accents := {}
		var area = Rect2i(coords * SIDE,Vector2i.ONE * SIDE)
		for item in WoodlandDetails.build(world, coords, visuals, ground):
			var p: Vector2i = item.cell
			if not area.grow(6).has_point(p): continue
			records[p] = [item.kind,item.get("drift_x",0)]
			if item.kind not in ["basalt","chalk","sandstone","fallen-log"]: continue
			var windfall: bool = item.kind == "fallen-log"
			var min_squared := 36 if windfall else 25
			for other in accents:
				if accents[other] == item.kind:
					check(p.distance_squared_to(other) > min_squared, "space around " + item.kind)
			accents[p] = item.kind
			if not area.has_point(p): continue
			if windfall:
				logs += 1
				continue
			rocks += 1
			check(ground.tile_at(p) == T.LAND and ground._trail(p) < .15 and
				IslandDetails.OUTCROPS.get(ground.kind_at(p)) == item.kind, "exposed stone follows dry bedrock")
		for step in IslandGround.OFFSETS:
			var neighbour = coords + step
			if not views.has(neighbour): continue
			var overlap = area.grow(4).intersection(Rect2i(neighbour * SIDE,area.size).grow(4))
			for y in range(overlap.position.y,overlap.end.y):
				for x in range(overlap.position.x,overlap.end.x):
					var cell = Vector2i(x,y)
					check(records.get(cell) == views[neighbour].get(cell), "same visible root across border " + str(cell))
		views[coords] = records
	check(rocks >= 3 and logs >= 3, "both ledges and windfalls present (%d and %d)" % [rocks,logs])

func _check_stands(preset: Dictionary) -> void:
	# Follow the woods as the habitat changes. Sample at two offsets so a
	# stand straddling one grid line still appears in the other set.
	var world: WorldData = IslandFixture.create(99, null, true).world
	var windows := {}
	for coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for local in chunk.objects:
			if chunk.objects[local] != T.TREE: continue
			var p: Vector2i = coords * SIDE + Vector2i(local.x, local.y)
			var crown: String = MeshObjectBuilder.variant_for(preset, p, world.world_seed).art
			for offset in [Vector2i.ZERO, Vector2i(12,8)]:
				var key = Vector3i((p.x + offset.x) / 24, (p.y + offset.y) / 16, offset.y)
				if not windows.has(key): windows[key] = {}
				var counts: Dictionary = windows[key]
				counts[crown] = counts.get(crown, 0) + 1
	var stands := 0
	for key in windows:
		var crowns: Dictionary = windows[key]
		var total = crowns.values().reduce(func(a,b): return a+b, 0)
		if total < 5: continue
		stands += 1
		check(crowns.size() >= 3 and crowns.values().max() <= total * .62,
			"distinct leaders in regional stand %s" % key)
	check(stands >= 8, "several stands retain a closed canopy")

func _check_land(world: WorldData) -> Array:
	var counts = [0,0,0,0,0,0]
	var pigments = {}
	for coords in world.chunks:
		if not world.chunks[coords].terrain.has(T.LAND): continue
		var ground = IslandGround.new(world,coords)
		# Check the full bank, including pairs straddling two chunk owners.
		if world.chunks[coords].terrain.has(T.MUD):
			for y in SIDE:
				for x in SIDE:
					var bank: Vector2i = coords * SIDE + Vector2i(x, y)
					var index = ground._index(bank)
					if ground.pools[index] > 2 or ground.kind_at(bank) != K.DAMP_SOIL: continue
					var connected := false
					for step in IslandGround.OFFSETS:
						if ground.kind_at(bank + step) == K.DAMP_SOIL and mini(ground.pools[index],
								ground.pools[ground._index(bank + step)]) == 1:
							connected = true
							break
					check(connected, "bare silt shares an edge with a shoreline shelf at " + str(bank))
		for y in range(1,SIDE,4):
			for x in range(1,SIDE,4):
				var p = coords * SIDE + Vector2i(x,y)
				if ground.tile_at(p) != T.LAND: continue
				var i = ground._index(p)
				var d = ground.district_at(p)
				var geo = p + world.climate_offset
				geo.x += WorldGeography.CIRCUMFERENCE if x < 16 else -WorldGeography.CIRCUMFERENCE
				var place := TerrainKernel.island_landscape(geo, world.climate_seed, ground.heights[i],
					ground.coast[i],ground.pools[i])
				check(d == place.x, "longitude repeats without a seam")
				if IslandDetails.OUTCROPS.has(ground.kind_at(p)):
					check(ground.kind_at(p) == [K.OCHRE,K.CHALK,K.CINDER][place.y], "bedrock matches the exposed face")
				counts[d] += 1
				if ground.kind_at(p) >= K.RUSH: pigments[ground.kind_at(p)] = true
	check(counts.slice(1).filter(func(n):return n > 16).size() >= 2, "recognisable regions before adding props")
	check(pigments.size() >= 2, "ground pigments reflect several districts")
	return counts

func _check_item(world: WorldData, item: Dictionary) -> void:
	var cell: Vector2i = item.cell
	var owner = WorldData.chunk_at(cell)
	var at = cell - owner * SIDE
	var chunk: WorldChunkData = world.chunks[owner]
	var index = at.y * SIDE + at.x
	check(chunk.terrain[index] != T.WATER and chunk.settlement[index] == 0, "outdoor ground")
	check(Art.exterior(chunk.settlement[Art.CELLS + index]) == item.kind, "root matches the serialized detail")
	for layer in [L.PATH, L.WALL, L.FLOOR, L.PLANT]:
		check(chunk.get_cell(at,layer) == -1, "keeps other layers free")
	var copy = ChunkCodec.decode(ChunkCodec.encode(chunk))
	check(copy != null and copy.settlement == chunk.settlement, "landmark survives transfer")

func _check_stream(visuals: TileVisuals) -> void:
	# The rock is in the western owner. The pond is in the eastern owner.
	# The shared portion of the pigment texture must agree byte for byte.
	var world = WorldData.new(128, 18)
	world.climate_enabled = true
	for y in range(4):
		for x in range(4):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(T.LAND)
			chunk.landform_height.resize(1024)
			chunk.landform_height.fill(3.0)
			world.chunks[Vector2i(x,y)] = chunk
	var west = Vector2i(1,1)
	var east = Vector2i(2,1)
	var root = Vector2i(62,48)
	var index = (root.y - SIDE) * SIDE + root.x - SIDE
	world.chunks[west].decorate(index,0,Art.exterior_id("travertine"))
	for y in range(15,18):
		world.chunks[east].terrain[y*SIDE+2] = T.WATER
		world.chunks[east].water_bodies[y*SIDE+2] = WorldTypes.WaterBody.POND
	var images = []
	for owner in [west,east]:
		var chunk = world.capture_region(owner)
		var places = Details.new(chunk,owner)
		var g = IslandGround.new(chunk,owner)
		g.place_aprons(places.furniture)
		images.append(g.texture_field(visuals.ground_transitions, owner == east).values)
	var wet = 0
	var depths = {}
	check(K.size() == IslandGround.CURRENT_BASE and IslandGround.CURRENT_BASE + 4 <= 32, "current fits above palette in five bits")
	var travel = {}
	var errors = 0
	for y in range(32,544):
		for x in range(16,48):
			var pigment = images[0][(y*576+512+x)*4]
			if (pigment & 31) in [K.RILL,K.GLEAM,K.SPRING_DEEP]:
				wet += 1
				depths[pigment >> 5] = true
			var material := int(pigment) & 31
			if material >= IslandGround.CURRENT_BASE and material < IslandGround.CURRENT_BASE + 4:
				travel[(material-IslandGround.CURRENT_BASE)*8 + (pigment >> 5)] = true
			if pigment != images[1][y*576+x]: errors += 1
	check(wet >= 60 and errors == 0 and depths.size() >= 5,"stream crosses compact and sheltered chunks, %d wet, %d errors" % [wet,errors])
	check(travel.size() >= 5,"moving glints cross owners, %d phases" % travel.size())
	# A spring in dry ground keeps a pool. Never cut a channel through
	# an uphill bank, a player edit, or to an ocean with a similar outline.
	for obstacle in ["ledge","floor","ocean"]:
		for y in range(15,19):
			world.chunks[east].landform_height[y*SIDE] = 7.0 if obstacle == "ledge" else 3.0
			world.chunks[east].set_cell(Vector2i(0,y),L.FLOOR,T.LAND if obstacle == "floor" else -1)
			world.chunks[east].water_bodies[y*SIDE+2] = WorldTypes.WaterBody.OCEAN if obstacle == "ocean" else WorldTypes.WaterBody.POND
		var sample = world.capture_region(west)
		var details = Details.new(sample,west)
		var ground = IslandGround.new(sample,west)
		ground.place_aprons(details.furniture)
		var springs = ground._springs
		check(springs.size() == 1 and springs[0].points.is_empty(),"spring respects "+obstacle)
		var mask = ground.texture_field(visuals.ground_transitions,true).values
		var has_eye = false
		var leak = false
		for y in range(294,330):
			for x in range(500,576):
				var ink = mask[y*576+x] & 31
				if ink >= IslandGround.CURRENT_BASE or (x >= 544 and ink in [K.GLEAM,K.RILL,K.SPRING_DEEP]): leak = true
				if ink == K.GLEAM: has_eye = true
		check(has_eye and not leak, "contained pool at "+obstacle)
		var used = {}
		for item in details.include_fixtures([],ground):
			check(not used.has(item.cell) and visuals.mesh_objects.presets.has(item.preset),"distinct spring detail")
			used[item.cell] = true
	world.chunks[west].set_cell(root-west*SIDE,L.FLOOR,T.LAND)
	check(Details.new(world,west).furniture.is_empty(), "a player edit removes the landmark")

# Tone bits must survive both layouts at the same world pixels. A seam
# crosses the middle of a tile here, with negative world coordinates.
func _check_terrain_ink(visuals: TileVisuals) -> void:
	var kernel := TerrainKernel.new()
	var masks = visuals.ground_transitions.coverage
	var materials := PackedByteArray()
	var slopes := PackedVector2Array()
	materials.resize(38*38)
	slopes.resize(36*36)
	for k in [K.GOLD,K.OCHRE,K.CHALK,K.CINDER,K.SHALE,K.WET]:
		materials.fill(k)
		var left := kernel.habitat_texture(Vector2i(-32,-32),materials,slopes,masks,false)
		var right := kernel.habitat_texture(Vector2i(0,-32),materials,slopes,masks,true)
		var lit := 0
		var dark := 0
		var errors := 0
		for y in range(32,544):
			for x in range(16,48):
				var ink = right[y*576+x]
				if ink != left[((y*576)+x+512)*4] or (ink & 31) != k: errors += 1
				lit += int((ink >> 5) == 1)
				dark += int((ink >> 5) == 2)
		check(errors == 0 and lit + dark < 512, "sparse registered texture on " + str(k))
		if k == K.WET: check(lit + dark == 0, "wet grass keeps its clean surface")
		else: check(lit > 0 and dark > 0, "light and shade agree on " + str(k))
