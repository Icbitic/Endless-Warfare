extends SceneTree

const Reference = preload("res://tests/reference/island_ground_reference.gd")
var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		if failures < 12: push_error("HABITAT_NATIVE: " + message)

func _initialize() -> void: call_deferred("_run")

func check_sites(ground: IslandGround) -> void:
	var halo = IslandDetails.HALO
	var period = IslandDetails.NEST_PERIOD
	var sites = ground.detail_sites(halo, IslandDetails.SITE_SALT, period)
	var area = Rect2i(ground.origin, Vector2i.ONE * WorldTypes.CHUNK_SIZE).grow(halo)
	# Check that compacting the ordinary empty cells never omits a possible
	# anchor or changes its placement key, including at very large origins.
	var j = 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var i = ground._index(Vector2i(x, y))
			var key = WorldTypes.coordinate_hash(x, y, ground.world.world_seed + IslandDetails.SITE_SALT)
			if j < sites.size() and sites[j] == i:
				check(sites[j+1] == key, "site keeps its original key")
				j += 2
				continue
			var tile = ground._tiles[i]
			if tile == WorldTypes.Tile.WATER:
				check(ground._banks[i] == 0 and ground._water_bodies[i] == WorldTypes.WaterBody.OCEAN, "all underwater anchors remain")
			else:
				check(tile == WorldTypes.Tile.LAND and ground.coast[i] > 5 and ground.pools[i] > 3
					and key % period != 0 and ground._kinds[i] not in IslandDetails.STONE_GROUND, "all land anchors remain")
			check(ground._plants[i] != WorldTypes.Tile.TREE, "all tree feet remain")
	check(j == sites.size(), "sites are unique, in row order and confined to the halo")
	check(ground.detail_sites(halo, 0, 0).is_empty(), "a zero placement period is invalid")
	check(ground.detail_sites(halo + WorldTypes.CHUNK_SIZE, 0, period).is_empty(), "a halo outside the grid is invalid")

func compare(world: WorldData, coords: Vector2i, visuals: TileVisuals, leaf_volume: int = 2) -> void:
	var actual = IslandGround.new(world,coords,leaf_volume)
	check_sites(actual)
	var expected = Reference.new(world,coords,leaf_volume)
	for key in ["land","mud","blocked","heights","crowns","coast","pools","trails"]:
		check(actual.get(key) == expected.get(key), "input field " + key + " at " + str(coords))
	for y in range(-3,35):
		for x in range(-3,35):
			var p = coords*32+Vector2i(x,y)
			check(actual._habitat(p) == expected._habitat(p), "batched habitat/relief at " + str(p))
			check(absf(actual.litter_amount(p)-expected.litter_amount(p)) < 1e-12, "leaf volume retains double precision at " + str(p))
			check(actual.leaf_kind(p) == expected.leaf_kind(p), "leaf thresholds at " + str(p))
			check(absf(actual.rock_potential(p)-expected.rock_potential(p)) < 1e-12, "geology at " + str(p))
			check(actual.sample(p) == expected.sample(p), "material/relief at " + str(p))
	var packed = actual.texture_field(visuals.ground_transitions)
	var reference = expected.texture_field(visuals.ground_transitions)
	# Pool storage intentionally occupies the previously empty coarse blue
	# channel. The independent pre-pooling reference still proves every other
	# packed byte, authored material boundary and slope remains unchanged.
	# Open terrain packs four native material indices per texel. Recover the
	# original red bytes and verify the entire coarse strip against the RGBA path.
	var compact = actual.texture_field(visuals.ground_transitions, true)
	var side: int = packed.size.x
	var pixels = side * side
	var indices = PackedByteArray()
	indices.resize(pixels)
	var planar: PackedByteArray = packed.values
	for i in pixels: indices[i] = planar[4 * i]
	check(compact.size * Vector2i(4, 1) == packed.size and compact.values.slice(0, pixels) == indices,
		"compact terrain preserves every material pixel at " + str(coords))
	for y in IslandGround.FIELD_SIZE:
		var a = pixels + y * side
		check(compact.values.slice(a, a + IslandGround.FIELD_SIZE * 4) == planar.slice(a * 4, a * 4 + IslandGround.FIELD_SIZE * 4),
			"compact terrain preserves slopes and pooling at " + str(coords))
	var original_bytes: PackedByteArray = planar.duplicate()
	for y in IslandGround.FIELD_SIZE:
		for x in IslandGround.FIELD_SIZE: original_bytes[((side + y) * side + x) * 4 + 2] = 0
	packed.values = original_bytes
	# The last four swatches are only selected on surveyed, climate-aware
	# islands. Every swatch in the existing (pre-district) atlas stays put.
	check(packed.palette.size() == IslandGround.Kind.size() and reference.palette.size() == IslandGround.Kind.RUSH,
		"district pigments extend the palette")
	packed.palette = packed.palette.slice(0, reference.palette.size())
	check(packed == reference, "every authored mask and existing packed channel at " + str(coords))
	for y in range(-16,48,7):
		for x in range(-16,48,7):
			var p = coords*32+Vector2i(x,y)
			for radius in [4,6]:
				check(actual.tree_count(p,radius) == WoodlandDetails._trees(world,p,radius), "tree integral matches direct square count")
	var ecology = IslandDetails.new(world,actual,visuals)
	# Compare the new categorical grid and cached neighbourhoods with direct
	# source queries, including the outer halo where queries must fall back.
	for y in range(-33,66,7):
		for x in range(-33,66,7):
			var p = coords*32+Vector2i(x,y)
			check(actual.kind_at(p) == Reference.kind(expected.sample(p)), "material lookup across the full captured halo")
			check(actual._trail(p) == expected._trail(p), "batched trail coverage keeps exact threshold inputs")
			var ruins = false
			var paths = expected._trail(p) > .08
			for dy in range(-5,6):
				for dx in range(-5,6):
					var q = p+Vector2i(dx,dy)
					if dx*dx+dy*dy <= 25:
						ruins = ruins or world.get_cell(q.x,q.y,WorldTypes.Layer.FLOOR) >= 0 or world.get_cell(q.x,q.y,WorldTypes.Layer.WALL) >= 0
					if dx*dx+dy*dy <= 9: paths = paths or world.get_cell(q.x,q.y,WorldTypes.Layer.PATH) >= 0
			check(ecology.near_ruins(p) == ruins and ecology.near_path(p) == paths, "cached ruin/path neighbourhood matches source cells")
			for kind in ["sapling","reeds","leafy-bush"]:
				check(WoodlandDetails.eligible(world,p,kind,visuals,actual) == WoodlandDetails.eligible(world,p,kind,visuals), "shore setback and blocked-root queries retain exact eligibility")

func check_climate() -> void:
	var world = WorldData.new(128, 99)
	for y in range(4):
		for x in range(4):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x,y)] = chunk
	var center = Vector2i(64, 64)
	world.set_cell(64, 64, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.climate_enabled = false
	var base = IslandGround.new(world, Vector2i.ONE)
	world.climate_enabled = true
	# Both owners see the same four chunks at this corner. Moving a latitude
	# boundary through it also exercises mixed temperate and regional samples.
	for latitude in [8, 25, 35, 45, 55, 61, 70, 77, -70]:
		world.climate_offset = WorldGeography.cell_at(-40, latitude) - center
		var a = IslandGround.new(world.capture_region(Vector2i.ONE), Vector2i.ONE)
		var b = IslandGround.new(world.capture_region(Vector2i(2,2)), Vector2i(2,2))
		for y in range(57, 71):
			for x in range(57, 71):
				var p = Vector2i(x,y)
				check(a.kind_at(p) == b.kind_at(p) and a._habitat(p) == b._habitat(p),
					"climate materials across a shared corner at " + str(latitude))
				if latitude == 45:
					check(a.sample(p) == base.sample(p), "temperate climate retains the base meadow")
		var root = center + Vector2i.LEFT
		var sample_center = WorldData.chunk_at(root) * 32 + Vector2i(16,16)
		var region = WorldClimate.normals(Vector2(sample_center + world.climate_offset), world.climate_seed)
		var cold = smoothstep(55.0, 76.0, absf(region.latitude))
		var expected = base.litter_amount(root) * (1.0 - cold * 0.95)
		check(expected > 0.0 and is_equal_approx(a.litter_amount(root), expected),
			"leaf cover responds to the source chunk's latitude")

func _run() -> void:
	check_climate()
	var kernel = TerrainKernel.new()
	check(kernel.habitat_samples(Vector2i.ZERO,99,2,{}).is_empty(),"malformed native inputs are rejected")
	check(kernel.habitat_layout(Vector2i.ZERO,99,2,{},{},PackedFloat64Array()).is_empty(),"malformed material layout inputs are rejected")
	for p in [Vector2i.ZERO,Vector2i(-10,-32),Vector2i(33554368,-33554432),Vector2i(-750000000,314159264)]:
		for offset in range(100):
			for salt in [94043,83021,70111,91291]:
				var point = p+Vector2i(offset,-offset)
				check(kernel.habitat_noise(point,salt,43,99) == Reference.noise_at(point,salt,43,99), "noise retains signed lattice and float precision")
	var visuals = TileVisuals.new()
	# Use a natural region for the habitat oracle. Narrow streets and
	# wheel tracks are covered by settlement_test.
	var profile = TerrainGenerationProfile.new()
	profile.ruin_density = 0
	var island: WorldData = IslandFixture.create(99,profile,false).world
	for coords in [Vector2i(5,6),Vector2i(6,7),Vector2i(5,8)]: compare(island.capture_region(coords),coords,visuals)
	for leaf_volume in [0,1,3]: compare(island.capture_region(Vector2i(6,7)),Vector2i(6,7),visuals,leaf_volume)
	for base in [Vector2i(-64,-64),Vector2i(33554368,-65536)]:
		var world = WorldData.new(0,99)
		# This oracle predates climate composition and tests the native base
		# fields. Regional composition has its own bounded-snapshot checks.
		world.climate_enabled = false
		world.notifications_enabled = false
		for y in range(96):
			for x in range(96):
				var tile = WorldTypes.Tile.WATER if x < 14 else (WorldTypes.Tile.MUD if y%17==0 else WorldTypes.Tile.LAND)
				world.set_cell(base.x+x,base.y+y,0,tile)
				if x>18 and (x+y*3)%19==0: world.set_cell(base.x+x,base.y+y,5,WorldTypes.Tile.TREE)
		compare(world,WorldData.chunk_at(base+Vector2i(32,32)),visuals)
	var finite = WorldData.new(40,99)
	finite.notifications_enabled = false
	for y in range(40):
		for x in range(40): finite.set_cell(x,y,0,WorldTypes.Tile.LAND if x>5 else WorldTypes.Tile.WATER)
	compare(finite,Vector2i.ONE,visuals)
	print("HABITAT_NATIVE_RESULT: ","PASS" if failures==0 else "FAIL","; failures=",failures)
	quit(int(failures>0))
