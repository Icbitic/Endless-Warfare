extends SceneTree

var failures = 0
var counts = {}
var groups = {}
var total = 0
var directory = "res://builds/validation/island_details_test"

func _initialize() -> void: call_deferred("_run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ISLAND_DETAILS: " + message)

func owned(values: Array[Dictionary], coords: Vector2i) -> Array[Dictionary]:
	return values.filter(func(item): return WorldData.chunk_at(item.cell) == coords)

func _check_worker_placement(world: WorldData, coords: Vector2i, visuals: TileVisuals) -> void:
	# Run the production path cold. Capture independent snapshots of the same
	# chunk so every plant offset, caster and contact pixel must agree.
	var jobs: Array[ChunkMeshJob] = [ChunkMeshJob.new(), ChunkMeshJob.new()]
	for job in jobs:
		job.coords = coords
		job.visuals = visuals
		job.snapshot = world.capture_region(coords)
	for job in jobs:
		job.task_id = WorkerThreadPool.add_task(job.build, true)
	for job in jobs:
		WorkerThreadPool.wait_for_task_completion(job.task_id)
	var a := jobs[0]
	var b := jobs[1]
	check(a.snapshot == null and b.snapshot == null and a.payload_bytes > 0 and a.payload_bytes == b.payload_bytes,
		"cold chunk builds finish and release their snapshots")
	check(not a.foliage.is_empty() and not b.foliage.is_empty() and a.foliage.meshes == b.foliage.meshes
		and a.foliage.casters == b.foliage.casters and a.foliage.grass == b.foliage.grass
		and a.contact == b.contact and a.island_ground == b.island_ground,
		"both workers reproduce the same vegetation, shadows and ground")

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	var visuals = TileVisuals.new()
	var library = visuals.mesh_objects
	check(library.presets["detail:fern"].variants.size() == 5, "fern patches mix low shoots, open fans and curled fronds")
	check(library.detail_kinds.size() == 11 + IslandDetails.KINDS.size() + IslandDetails.REGIONAL_KINDS.size(), "only the active object kinds load")
	check(library.presets["woodland:tree"].variants.size() == 21 and library.detail_lightloom_entries.size() == 8, "the temperate conifers and eight small foliage drawings are registered")
	var definitions: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/island-details/details.json"))
	var one_cell = {}
	for entry: Dictionary in definitions.variants:
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest))
		var art = LightloomTreeGeometry.image(manifest.art)
		var native = Vector2i(manifest.native_size[0], manifest.native_size[1])
		var pivot = Vector2i(manifest.root[0], manifest.root[1])
		check(art.get_size() == native and art.get_used_rect().has_area(), entry.name + " keeps its registered canvas")
		check(pivot == Vector2i(art.get_width() / 2, art.get_height()), entry.name + " root stays at the foot of the drawing")
		if manifest.physical_form in ["plant", "wood", "rock"]:
			var shapes: Array = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry)).primitives
			_check_leaf_fit(art, shapes, entry.name, 0.8, 0.25)
		check(art.get_size() in [Vector2i(16,16),Vector2i(24,24),Vector2i(40,40)], "new assets have a fixed 16, 24 or 40 pixel canvas")
		if art.get_width() == WorldTypes.CELL_PIXELS: one_cell[entry.kind] = true
		check(Vector2i(manifest.logical_cell_size[0],manifest.logical_cell_size[1]) == Vector2i.ONE * WorldTypes.CELL_PIXELS and not manifest.adaptive_resolution, "art never changes the logical grid or adapts resolution")
		check(bool(manifest.submerged) == (entry.kind in IslandDetails.SUBMERGED), "marine paint is tagged for underwater optics")
		var colours = {}
		for y in range(art.get_height()):
			for x in range(art.get_width()):
				var pixel = art.get_pixel(x,y)
				check(pixel.a in [0.0,1.0], "native alpha is binary")
				if pixel.a > .5: colours[pixel.to_rgba32()] = true
		# The pink bloom sits above the shrub's seven leaf and contour inks.
		var budget = 8 if entry.kind == "flowering-shrub" else 7
		check(colours.size() <= budget, "compact native palette for " + entry.name)
	check(one_cell.size() == 22 and one_cell.has("submerged-rock") and one_cell.has("mossy-rock") and one_cell.has("lichen-rock") and not one_cell.has("short-grass"),
		"22 prop types include a one-cell painting, including shore and submerged stones")
	_check_ground_drawings(library)
	var undergrowth: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/woodland-details/details.json"))
	for entry: Dictionary in undergrowth.variants:
		if entry.lighting != "simple": continue
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest))
		var shapes: Array = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry)).primitives
		_check_leaf_fit(LightloomTreeGeometry.image(manifest.art), shapes, entry.name, 0.9, 0.12)
	var regional: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/biome-details/details.json"))
	for entry: Dictionary in regional.variants:
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest))
		if manifest.physical_form != "plant": continue
		var shapes: Array = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry)).primitives
		var plant: String = entry.manifest.get_base_dir().get_file()
		var art = LightloomTreeGeometry.image(manifest.art)
		if entry.kind == "tropical-fern":
			_check_leaf_fit(art, shapes, plant, 0.89, 0.1)
		elif entry.kind in ["heath", "dry-sage"]:
			_check_leaf_fit(art, shapes, plant, 0.75, 0.1)
		elif entry.kind in ["dry-grass", "mangrove-seedling", "strawflower"]:
			_check_leaf_fit(art, shapes, plant, 0.8, 0.25)
		else:
			_check_leaf_fit(art, shapes, plant, 0.67, 0.22)
	var feature = IslandFixture.woodland_ruin()
	var world: WorldData = feature.world
	_check_worker_placement(world, WorldData.chunk_at(feature.start), visuals)
	var water = WorldData.new(96,99)
	water.notifications_enabled = false
	for y in range(3):
		for x in range(3):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.WATER)
			water.chunks[Vector2i(x,y)] = chunk
	var water_field = IslandGround.new(water,Vector2i.ONE)
	check(WoodlandDetails.build(water,Vector2i.ONE,visuals,water_field).is_empty(),"a complete open-ocean halo has no shore decoration")
	for chunk: WorldChunkData in water.chunks.values(): chunk.water_bodies.fill(WorldTypes.WaterBody.POND)
	water_field = IslandGround.new(water,Vector2i.ONE)
	check(WoodlandDetails.build(water,Vector2i.ONE,visuals,water_field).any(func(item):return item.kind == "lily-pad"),"open freshwater retains its floating plants without a bank in the captured halo")
	_check_pond_margin(water, visuals)
	_check_headland(water, visuals)
	var saved = world.snapshot()
	var roots = {}
	var placements: Array[Dictionary] = []
	var trunk_companions = 0
	var stone_pockets = 0
	var shelf_pairs = 0
	var upper_beach = 0
	var bluffs = 0
	for coords: Vector2i in world.chunks:
		var snapshot = world.capture_region(coords)
		var field = IslandGround.new(snapshot,coords)
		var items = owned(WoodlandDetails.build(snapshot,coords,visuals,field),coords)
		var ecology = IslandDetails.new(world,IslandGround.new(world,coords),visuals)
		for item in items:
			check(not roots.has(item.cell), "one cosmetic root per cell")
			if item.get("groundcover", false):
				check(field._trail(item.cell) <= 0.45, "plant colonies keep the worn tread visible")
			if item.get("habitat","") == "tree-foot":
				trunk_companions += 1
				check(field.plant_at(item.group) == WorldTypes.Tile.TREE and item.cell.distance_squared_to(item.group) <= 5, "a trunk companion belongs to a real adjacent conifer")
			if item.get("habitat","") == "stone-pocket":
				check(field.kind_at(item.group) in IslandDetails.STONE_GROUND, "chips and tufts belong to exposed stone")
				check(item.cell.distance_squared_to(item.group) <= 2, "a tuft only grows on the edge of its stone pocket")
				if item.cell == item.group:
					check(item.kind in IslandDetails.STONE_CHIPS, "each stone pocket has a small anchor")
					stone_pockets += 1
			if item.get("habitat","") == "sea-bluff":
				bluffs += 1
				check(field.tile_at(item.cell) == WorldTypes.Tile.LAND and field._trail(item.cell) < .09, "cliff plants leave paths and sand open")
				for y in range(-1,2):
					for x in range(-1,2):
						check(field.tile_at(item.cell + Vector2i(x,y)) != WorldTypes.Tile.WATER, "root scatter clears even diagonal waves")
			if item.get("habitat","") == "upper-beach":
				check(field.tile_at(item.group) == WorldTypes.Tile.SAND and ecology.eligible(item.cell,item.kind), "dune groups belong on dry upper beaches")
				upper_beach += 1
			if item.get("habitat","") == "seabed" and item.cell != item.group:
				check(item.water_depth > 0.0 and item.cell.distance_squared_to(item.group) <= 2, "coastal vegetation stays by its underwater anchor")
				shelf_pairs += 1
			roots[item.cell] = true
			if item.kind in IslandDetails.SUBMERGED:
				for offset in IslandDetails.ROOT_DIRECTIONS:
					var next: Vector2i = item.cell + offset
					check(field.tile_at(next) == WorldTypes.Tile.WATER and ecology.body(next) == ecology.body(item.cell),
						"a submerged drawing clears the bank even across diagonal corners")
			if item.kind in ["tide-stone", "marsh-rush", "lily-pad"]:
				var limit = {"lily-pad":1.65, "tide-stone":1.55, "marsh-rush":1.1}[item.kind]
				check(absf(item.water_depth) > 0.0 and absf(item.water_depth) <= limit, "emergent objects need shallow water")
				check((item.water_depth < 0.0) == (ecology.body(item.cell) == WorldTypes.WaterBody.POND), "depth sign identifies freshwater")
				if item.kind == "lily-pad":
					check(item.water_depth < 0.0 and item.cell.distance_squared_to(item.group) <= 2, "lilies share a freshwater root")
				else:
					for offset in IslandDetails.ROOT_DIRECTIONS:
						check(field.tile_at(item.cell + offset) == WorldTypes.Tile.WATER, "the wet rim clears the raised bank")
			counts[item.kind] = counts.get(item.kind,0) + 1
			var group = [item.get("habitat","legacy"),item.group]
			groups[group] = groups.get(group,0) + 1
			if IslandDetails.KINDS.has(item.kind): check(ecology.eligible(item.cell,item.kind), "objects respect real habitats and structural clearances: " + item.kind)
			if item.kind in IslandDetails.SUBMERGED:
				check(ecology.near_bank(item.cell) and absf(item.water_depth) <= 8.0, "open ocean remains free of decorative objects")
		placements.append_array(items)
		if coords.x % 3 == 0 and coords.y % 3 == 0:
			check(items == owned(WoodlandDetails.build(world,coords,visuals,IslandGround.new(world,coords)),coords), "bounded snapshots preserve owned placements")
	check(trunk_companions > 10, "the production island contains planted tree-foot colonies")
	check(bluffs > 0 and shelf_pairs > 0 and upper_beach > 0, "dry and submerged parts of the shore each have plant colonies")
	check(stone_pockets > 0, "the production island contains small gravel patches with loose stones")
	check(saved == world.snapshot(), "decoration never changes simulation or saved terrain")
	for base in [Vector2i(-64,-64),Vector2i(33554368,-65504)]:
		var remote = WorldData.new(0,99)
		remote.climate_enabled = false # Isolate the established temperate seam contract.
		remote.notifications_enabled = false
		for y in range(96):
			for x in range(96): remote.set_cell(base.x+x,base.y+y,0,WorldTypes.Tile.LAND)
		for y in range(39,46):
			for x in range(29,36):
				var p = base + Vector2i(x,y)
				remote.set_cell(p.x,p.y,0,WorldTypes.Tile.WATER)
				var owner = WorldData.chunk_at(p)
				var local = p - owner * 32
				remote.chunks[owner].water_bodies[local.y * 32 + local.x] = WorldTypes.WaterBody.POND
		for p in [Vector2i(26,51),Vector2i(39,54),Vector2i(49,56)]:
			remote.set_cell(base.x+p.x,base.y+p.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
		var owner = WorldData.chunk_at(base + Vector2i(31,48))
		var snapshot = remote.capture_region(owner)
		var left = WoodlandDetails.build(snapshot,owner,visuals,IslandGround.new(snapshot,owner))
		snapshot = remote.capture_region(owner + Vector2i.RIGHT)
		var right = WoodlandDetails.build(snapshot,owner + Vector2i.RIGHT,visuals,IslandGround.new(snapshot,owner + Vector2i.RIGHT))
		var overlap = Rect2i(owner * 32 + Vector2i(24,8),Vector2i(16,16))
		check(left.filter(func(item):return overlap.has_point(item.cell)) == right.filter(func(item):return overlap.has_point(item.cell)), "habitat groups agree across signed and distant chunk seams")
	var density = float(placements.size()) / feature.report.land_cells
	check(density > 0.03 and density < 0.15, "grouped decoration stays proportional to the surveyed land area")
	for kind in ["butterfly", "bee", "grasshopper", "crab", "shorebird", "frog", "dragonfly",
	"mussels", "limpets", "bird-nest", "eggs", "bird-tracks", "crab-tracks", "burrow", "anthill"]:
		check(not counts.has(kind) and not library.presets.has("detail:" + kind),
			"retired wildlife cannot spawn or occupy a mesh slot: " + kind)
	var marine = 0
	for kind in IslandDetails.SUBMERGED:
		marine += counts.get(kind,0)
		var preset: Dictionary = library.presets["detail:"+kind]
		check(preset.variants.size() >= 5, "distinct stones, eelgrass and rockweed on the shallow shelf")
		for variant in preset.variants:
			var part: Dictionary = library.batches[variant.parts[0]]
			check(part.water_reflection == false and part.material.get_shader_parameter("prop_surface") == WoodlandPropGeometry.Surface.SUBMERGED, "underwater props do not reflect as floating objects")
	for kind in ["lily-pad", "marsh-rush", "tide-stone"]:
		for variant in library.presets["detail:" + kind].variants:
			var part: Dictionary = library.batches[variant.parts[0]]
			check(part.water_reflection == (kind != "lily-pad"), "only plants and stones above the waterline reflect: " + kind)
	var sea = feature.heights.size() - feature.report.land_cells
	check(marine > 0 and marine*1000 < sea, "small coastal beds occupy less than one ocean cell per thousand")
	for name in ["shells","seaweed","driftwood","lily-pad","marsh-rush","tide-stone","pottery","masonry","clover","fern"]:
		check(counts.get(name,0) > 0, "production fixture contains habitat-specific object " + name)
	var grouped = 0
	for n in groups.values():
		if n >= 2: grouped += n
	check(grouped > placements.size() * .5, "most props belong to small groups")
	var report = {"failures":failures,"types_loaded":library.detail_kinds.size(),"island_types":49,"new_types":25,"one_cell_types":one_cell.size(),
		"counts":counts,"total":placements.size(),"per_land_cell":density,"sea_cells":sea,"grouped":grouped,"trunk_companions":trunk_companions,"marine":marine,"marine_max_distance_cells":6,"cell_native":WorldTypes.CELL_PIXELS,"max_prop_native":40,
		"adult_native":library.lightloom_entries[0].bundle.manifest.native_size,"adaptive_resolution":false,"simulation_unchanged":saved == world.snapshot()}
	FileAccess.open(directory.path_join("placement-qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t") + "\n")
	var locations = []
	for item in placements: locations.append({"cell":[item.cell.x,item.cell.y],"kind":item.kind,"habitat":item.get("habitat","legacy"),"water_depth":item.get("water_depth",0.0)})
	FileAccess.open(directory.path_join("placements.json"),FileAccess.WRITE).store_string(JSON.stringify(locations,"\t") + "\n")
	print("ISLAND_DETAILS_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(report))
	quit(0 if failures == 0 else 1)

# A skerry joins two chunks. Each side should see the same plants even
# when only the adjacent halo is available. Its submerged shelf has
# actual relief, followed by a deep channel and a clear open ocean.
func _check_pond_margin(water: WorldData, visuals: TileVisuals) -> void:
	# With seed 99 a higher-ranked site lies two rows south, across a seam.
	# It may crowd out the shallow patch only if it can grow a pad itself.
	var bank := Vector2i(31, 60)
	var rival := Vector2i(32, 62)
	for chunk: WorldChunkData in water.chunks.values():
		chunk.elevation.resize(1024)
		chunk.elevation.fill(-6.0)
	for site in [bank, rival]:
		var owner := WorldData.chunk_at(site)
		var local: Vector2i = site - owner * 32
		water.chunks[owner].elevation[local.y * 32 + local.x] = -1.0
		for side in [Vector2i.DOWN, Vector2i.ONE]:
			var field := IslandGround.new(water, side)
			var pads := WoodlandDetails.build(water, side, visuals, field).filter(
				func(item): return item.kind == "lily-pad")
			check(pads.size() == 1 and pads.front().cell == site, "only shallow pond sites compete across a seam")

func _check_headland(world: WorldData, visuals: TileVisuals) -> void:
	var center = Vector2i(32, 47)
	var left = Vector2i(0, 1)
	var right = Vector2i.ONE
	for coords: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		chunk.water_bodies.fill(WorldTypes.WaterBody.OCEAN)
		chunk.elevation.resize(1024)
		for index in 1024:
			var cell = coords * 32 + Vector2i(index % 32, index / 32)
			var offset = (cell - center).abs()
			var rise = 3.6 - Vector2(offset.x * .58, offset.y).length()
			chunk.terrain[index] = WorldTypes.Tile.LAND if rise > 0.0 else WorldTypes.Tile.WATER
			chunk.elevation[index] = rise if offset.x < 10 else -20.0
	world.climate_enabled = true
	for latitude in [8.0, 25.0, 45.0, 61.0, 78.0]:
		world.climate_offset = WorldGeography.cell_at(0.0, latitude) - center
		var before = world.snapshot()
		var previous = []
		for owner in [left, right]:
			var halo = world.capture_region(owner)
			var field = IslandGround.new(halo, owner)
			var items = WoodlandDetails.build(halo, owner, visuals, field)
			var ridge = []
			var shelf = []
			for item in items:
				if item.get("habitat") == "headland":
					check(field.coast[field._index(item.cell)] >= 2 and IslandDetails.kind_allowed(halo, item.cell, item.kind), "sheltered roots respect the biome and high-water line")
					ridge.append([item.cell,item.kind,item.group])
				elif item.kind in IslandDetails.SUBMERGED:
					check(item.water_depth > 0.0 and item.water_depth <= 8.0 and is_equal_approx(item.water_depth,-halo.elevation_at(item.cell)), "real depth controls each submarine planting")
					shelf.append([item.cell,item.kind,item.water_depth])
			check(ridge.size() >= 2 and ridge.size() <= 7, "one small headland group at latitude %s" % latitude)
			if not previous.is_empty(): check(previous == [ridge,shelf], "the same ridge and shelf from either chunk")
			previous = [ridge,shelf]
		check(before == world.snapshot(), "headland scenery leaves the world alone")

func _check_leaf_fit(art: Image, shapes: Array, plant: String, min_coverage: float, max_spill: float) -> void:
	check(shapes.size() <= 8, plant + " fits the lighting shader including its contact")
	var painted = 0
	var hits = 0
	var gaps = 0
	for y in range(art.get_height()):
		for x in range(art.get_width()):
			var leaf = art.get_pixel(x,y).a > 0.5
			painted += int(leaf)
			for shape: Dictionary in shapes:
				if shape.role != "crown": continue
				var p: Array = shape.projection
				var delta = Vector2(x+0.5-p[0], y+0.5-p[1]) / Vector2(p[2],p[3])
				if delta.length_squared() > 1.0: continue
				hits += int(leaf)
				gaps += int(not leaf)
				break
	check(hits >= min_coverage * painted and gaps < max_spill * painted, plant + " covers the drawing and keeps gaps open")

func _check_ground_drawings(library: MeshObjectLibrary) -> void:
	# Snow turns petals into seed heads. Berries and white tufts can share
	# the motion preset, so they need an independent surface flag.
	var flowers = ["saxifrage", "heath", "wildflowers", "hibiscus"]
	for kind in flowers + ["bearberry", "cloudberry", "cottongrass", "tide-stone"]:
		var preset: Dictionary = library.presets["detail:" + kind]
		for variant in preset.variants:
			var part: Dictionary = library.batches[variant.parts[0]]
			check((part.material.get_shader_parameter("prop_surface") == WoodlandPropGeometry.Surface.BLOSSOM) == (kind in flowers),
				"winter flower treatment for " + kind)
	# Measure the actual ink and sample weights. Canvas padding and the
	# number of catalogue entries say little about the visible proportions.
	var litter: Dictionary = library.presets["detail:conifer-litter"]
	var small_weight = 0.0
	var last = 0.0
	for i in range(litter.variants.size()):
		var name: String = litter.variants[i].art.trim_prefix("detail:")
		var ink = LightloomTreeGeometry.image("res://asset/vegetation/biome-details/%s/art.png" % name).get_used_rect()
		if maxi(ink.size.x, ink.size.y) <= 12:
			small_weight += litter.distribution[i] - last
		last = litter.distribution[i]
	check(litter.variants.size() >= 8 and small_weight > 0.85, "small cones and loose needles dominate the spruce floor")
	var heath: Dictionary = library.presets["detail:heath"]
	var seen = {}
	var tall = 0
	for y in range(16):
		for x in range(16):
			var name: String = MeshObjectBuilder.variant_for(heath, Vector2i(x, y), 83).art
			seen[name] = true
			tall += int(name == "detail:heath-bells")
	check(seen.size() >= 8 and tall == 16, "one tall flower per complete patch, among low heather shoots")
