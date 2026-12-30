extends SceneTree

var failures = 0
var checked_pixels = 0
var counts = {}

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ISLAND_GROUND: " + message)

func check_pooling(visuals: TileVisuals) -> Dictionary:
	var world = WorldData.new(96,99)
	world.notifications_enabled = false
	for cy in range(3):
		for cx in range(3):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.WATER if cx == 0 else WorldTypes.Tile.LAND)
			chunk.landform_height.resize(1024)
			chunk.landform_height.fill(10.0)
			world.chunks[Vector2i(cx,cy)] = chunk
	for entry in [[Vector2i(48,48),9.0],[Vector2i(56,48),11.0],[Vector2i(47,56),8.0],[Vector2i(49,56),12.0]]:
		var p: Vector2i = entry[0]
		world.chunks[WorldData.chunk_at(p)].landform_height[(p.y % 32) * 32 + p.x % 32] = entry[1]
	_check_scuffs(world, visuals)
	var ground = IslandGround.new(world,Vector2i.ONE)
	var storage = {"hollow":ground.pooling_at(Vector2i(48,48)),"flat":ground.pooling_at(Vector2i(52,52)),
		"crest":ground.pooling_at(Vector2i(56,48)),"slope":ground.pooling_at(Vector2i(48,56)),
		"shore":ground.pooling_at(Vector2i(33,48)),"inland_margin":ground.pooling_at(Vector2i(36,48))}
	check(storage.hollow > storage.flat and storage.flat > storage.crest and storage.slope == 0.0,
		"real hollows retain more rain than flat ground, crests and draining slopes")
	check(storage.shore == 0.0 and storage.inland_margin > 0.0 and storage.inland_margin < storage.flat,
		"coastal drainage reduces pooling continuously before the shoreline")
	var original = ground.texture_field(visuals.ground_transitions)
	for chunk: WorldChunkData in world.chunks.values():
		for i in range(1024):
			if chunk.terrain[i] == WorldTypes.Tile.LAND: chunk.terrain[i] = WorldTypes.Tile.SAND
	var sand = IslandGround.new(world,Vector2i.ONE).texture_field(visuals.ground_transitions)
	var next = IslandGround.new(world,Vector2i(2,1)).texture_field(visuals.ground_transitions)
	var identical = true
	var seamless = true
	for y in range(36):
		for x in range(36):
			var offset = ((576 + y) * 576 + x) * 4 + 2
			identical = identical and original.values[offset] == sand.values[offset]
		for x in range(4):
			var a = ((576 + y) * 576 + 32 + x) * 4 + 2
			var b = ((576 + y) * 576 + x) * 4 + 2
			seamless = seamless and sand.values[a] == next.values[b]
	check(identical,"changing grass to sand cannot cut or move the terrain pooling mask")
	check(seamless,"shared pooling samples agree across owner chunk boundaries")
	return storage

func _check_compact(full: Dictionary, compact: Dictionary) -> void:
	var side: int = full.size.x
	check(compact.size * Vector2i(4,1) == full.size and compact.values.size() * 4 == full.values.size(),
		"open ground uses one byte per native material")
	var rgba: PackedByteArray = full.values
	var packed: PackedByteArray = compact.values
	for pixel in range(side * side):
		if packed[pixel] != rgba[pixel * 4]:
			check(false, "compact field changed native material at pixel %s" % pixel)
			return
	for row in range(IslandGround.FIELD_SIZE):
		var start = (side + row) * side
		var length = IslandGround.FIELD_SIZE * 4
		check(packed.slice(start, start + length) == rgba.slice(start * 4, start * 4 + length),
			"pooling and filtered relief survive packing")

# The stone sits against a chunk boundary. Both owners must agree on the
# planted foot and on the soil underneath, even with different field packing.
func _check_scuffs(world: WorldData, visuals: TileVisuals) -> void:
	var cell = Vector2i(63, 48)
	var prior = PackedByteArray()
	for owner in [Vector2i(1, 1), Vector2i(2, 1)]:
		var ground = IslandGround.new(world, owner)
		ground._kinds.fill(IslandGround.Kind.MEADOW)
		var index = ground._index(cell)
		ground._kinds[index] = IslandGround.Kind.GRAVEL
		var details: Array[Dictionary] = []
		IslandDetails.new(world, ground, visuals)._stone_pocket(cell, index, 15, details)
		check(details.size() == 1 and details[0].get("scuff", false), "solitary gravel anchors its own stone")
		var layout = MeshObjectBuilder.Layout.new(visuals, world, owner, world.world_seed)
		ground.place_scuffs(details, layout)
		var compact = owner.x == 2
		var field = ground.texture_field(visuals.ground_transitions, compact)
		var start = (cell - ground.origin + Vector2i.ONE * (IslandGround.MARGIN - 1)) * WorldTypes.CELL_PIXELS
		var patch = PackedByteArray()
		for y in range(start.y, start.y + 48):
			for x in range(start.x, start.x + 48):
				patch.append(field.values[(y * 576 + x) * (1 if compact else 4)])
		var exposed = patch.count(IslandGround.Kind.GRAVEL)
		check(exposed > 24 and exposed < 128, "a short scuff fits under the pebbles")
		if not prior.is_empty(): check(patch == prior, "both field owners paint the same mineral patch")
		prior = patch

func _check_field_edges(visuals: TileVisuals) -> void:
	var edges = visuals.ground_transitions
	var original = visuals.terrain_transitions.coverage
	for corners in 16:
		if corners not in [3,5,10,12]:
			check(edges.coverage[corners] == original[corners], "preserve painted turns and diagonal joins")
			continue
		check(edges.coverage[corners].size() > original[corners].size(), "vary long habitat edges separately from floors")
		for mask in edges.coverage[corners]:
			var previous = 0
			var run = 0
			for i in edges.side:
				var depth = 0
				for j in edges.side:
					depth += mask[i * edges.side + j if corners in [5,10] else j * edges.side + i]
				if i > 0 and previous != depth:
					check(run >= 2 and absi(depth - previous) == 1, "avoid single pixel teeth on straight field edges")
					run = 0
				run += 1
				previous = depth
			check(run >= 2, "a field edge settles before the next tile")

# Four workers share a planted bench. Its earth and front riser must
# agree byte-for-byte at the corner, including the unplanted ends.
func _check_bench(visuals: TileVisuals) -> void:
	const Art = preload("res://core/world/settlement_art.gd")
	const Details = preload("res://core/rendering/settlement_details.gd")
	var world = WorldData.new(64, 413)
	world.notifications_enabled = false
	for cy in 2:
		for cx in 2:
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(cx, cy)] = chunk
	for y in range(28, 33):
		for x in range(29, 36):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
			var chunk: WorldChunkData = world.chunks[WorldData.chunk_at(Vector2i(x, y))]
			chunk.decorate(y % 32 * 32 + x % 32, 0, Art.exterior_id("barley") if y == 31 else Art.YARD)
	world.set_cell(31, 33, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
	var prior = PackedByteArray()
	for owner: Vector2i in world.chunks:
		var ground = IslandGround.new(world, owner)
		ground.beds = Details.new(world, owner).furrows
		check(ground.beds.has(Vector2i(32, 31)) and not ground.beds.has(Vector2i(31, 33)),
			"the bench includes planted stalks and stops at player soil")
		var compact = owner.x == 1
		var field = ground.texture_field(visuals.ground_transitions, compact)
		var start = (Vector2i(30, 30) - ground.origin + Vector2i.ONE * IslandGround.MARGIN) * WorldTypes.CELL_PIXELS
		var patch = PackedByteArray()
		for y in range(start.y, start.y + 64):
			for x in range(start.x, start.x + 64):
				patch.append(field.values[(y * 576 + x) * (1 if compact else 4)])
		check(patch.count(IslandGround.Kind.TILLED) > 1500 and patch.count(IslandGround.Kind.PAVER) > 16,
			"furrows and retaining course meet without a grass gap")
		if not prior.is_empty(): check(patch == prior, "all four owners paint the same bed")
		prior = patch

func _run() -> void:
	var visuals = TileVisuals.new()
	_check_field_edges(visuals)
	_check_bench(visuals)
	var pooling = check_pooling(visuals)
	var world: WorldData = IslandFixture.woodland_ruin().world
	var saved = world.snapshot()
	var relief = 0
	var joins = 0
	var open_meadow = 0
	var open_cells = 0
	for coords: Vector2i in world.chunks:
		var snapshot = world.capture_region(coords)
		var local = IslandGround.new(snapshot, coords)
		var complete = IslandGround.new(world, coords)
		for y in range(32):
			for x in range(32):
				var p = coords * 32 + Vector2i(x, y)
				var value = local.sample(p)
				check(value == complete.sample(p), "owned materials and relief agree with the complete world")
				if world.get_cell(p.x, p.y, 0) != WorldTypes.Tile.LAND: continue
				var kind = IslandGround.Kind.keys()[IslandGround.kind(value)]
				counts[kind] = counts.get(kind, 0) + 1
				if complete.crowns[complete._index(p)] < .05:
					open_cells += 1
					open_meadow += int(kind == "MEADOW")
				relief += int(Vector2(value[1].z, value[1].w).length() > .04)
		# Sample production chunks on a shore, a pond and a forest boundary.
		if coords not in [Vector2i(5,6), Vector2i(6,7), Vector2i(5,8)]: continue
		var field = local.texture_field(visuals.ground_transitions)
		_check_compact(field, local.texture_field(visuals.ground_transitions, true))
		check(field.size == Vector2i(576,612), "one packed field retains 16 native pixels per cell")
		var bytes: PackedByteArray = field.values
		var right = IslandGround.new(world.capture_region(coords + Vector2i.RIGHT), coords + Vector2i.RIGHT).texture_field(visuals.ground_transitions)
		for y in range(512):
			for x in range(32):
				var left_pixel = ((y + 32) * 576 + 512 + 16 + x) * 4
				var right_pixel = ((y + 32) * 576 + 16 + x) * 4
				check(bytes[left_pixel] == right.values[right_pixel], "native corner masks agree across clipped chunk halves")
				checked_pixels += 1
		for y in range(0,32,4):
			for x in range(0,32,4):
				var p = coords * 32 + Vector2i(x,y)
				var materials = [IslandGround.kind(local.sample(p)), IslandGround.kind(local.sample(p + Vector2i.RIGHT)),
					IslandGround.kind(local.sample(p + Vector2i.DOWN)), IslandGround.kind(local.sample(p + Vector2i.ONE))]
				if materials.all(func(value): return value == materials[0]): continue
				var backing = IslandGround.Kind.MEADOW if IslandGround.Kind.MEADOW in materials else materials[0]
				var expected = visuals.ground_transitions.compose(materials, IslandGround.LAYERS, backing, WorldTypes.coordinate_hash(p.x,p.y,1))
				for py in range(16):
					for px in range(16):
						var index = ((y * 16 + 40 + py) * 576 + x * 16 + 40 + px) * 4
						check(bytes[index] == expected[py * 16 + px], "ground joins use authored corner pixels at the original registration")
				joins += 1
	check(saved == world.snapshot(), "ground fields never change simulation, water depth, objects or saved terrain")
	var total = 0
	for count in counts.values(): total += count
	check(open_meadow > open_cells * .95, "open clearings retain quiet meadow between sparse accents")
	var litter_counts = []
	for level in range(4):
		var leaves = IslandGround.new(world,Vector2i(5,8),level)
		var covered = 0
		for y in range(32):
			for x in range(32):
				var p = Vector2i(5,8)*32+Vector2i(x,y)
				covered += int(IslandGround.kind(leaves.sample(p)) in [IslandGround.Kind.LITTER_LIGHT,IslandGround.Kind.LITTER,IslandGround.Kind.LITTER_DEEP])
		litter_counts.append(covered)
	check(litter_counts[0] == 0 and litter_counts[1] > 0 and litter_counts[3] > litter_counts[2] and litter_counts[2] > litter_counts[1], "connected canopy litter increases with all four volume settings")
	for y in range(-10,10):
		for x in range(-10,10):
			var rect = IslandGround.patch_rect(Vector2i(x,y), world.world_seed)
			check(rect.size.x in [1,2] and rect.size.y in [1,2], "accents are one cell, occasionally two, without large rectangular paint blocks")
	check(counts.has("ROCK") and counts.has("WET") and counts.has("TRAIL") and counts.has("DRY"), "coast, wet hollow, bedrock and real path-end trail occur")
	check(relief > 100 and joins > 0 and checked_pixels > 10000, "relief and material joins were exercised")
	# Integer world addressing must not change relative chunk registration.
	for base in [Vector2i(-64,-64), Vector2i(33554368,-33554432)]:
		var remote = WorldData.new(0,99)
		remote.notifications_enabled = false
		for y in range(96):
			for x in range(96): remote.set_cell(base.x + x,base.y + y,0,WorldTypes.Tile.LAND)
		var coords = WorldData.chunk_at(base + Vector2i(32,32))
		var first = IslandGround.new(remote.capture_region(coords),coords)
		var second = IslandGround.new(remote,coords)
		for y in range(32):
			for x in range(32):
				var p = coords * 32 + Vector2i(x,y)
				check(first.sample(p) == second.sample(p), "signed and remote owned samples remain stable")
	var report = {"failures":failures,"counts":counts,"native_seam_pixels":checked_pixels,"joins":joins,"pooling":pooling,
		"quiet_meadow_fraction":float(counts.get("MEADOW",0))/maxi(1,total),"simulation_unchanged":saved == world.snapshot(),
		"open_meadow_fraction":float(open_meadow)/maxi(1,open_cells),"litter_coverage_by_level":litter_counts,
		"transition_family":"TerrainTransitionMasks","cell_native":WorldTypes.CELL_PIXELS,"trees_native":40,"prop_max_native":40}
	DirAccess.make_dir_recursive_absolute("res://builds/validation/island_ground_test")
	FileAccess.open("res://builds/validation/island_ground_test/ground-qa.json",FileAccess.WRITE).store_string(JSON.stringify(report,"\t") + "\n")
	print("ISLAND_GROUND_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(report))
	quit(0 if failures == 0 else 1)
