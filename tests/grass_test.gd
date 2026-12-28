extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("GRASS: " + message)

func _run() -> void:
	_check_grass_edge()
	var cells: Array[PackedInt32Array] = []
	for layer in range(WorldTypes.LAYER_COUNT):
		var values = PackedInt32Array()
		values.resize(34 * 34)
		values.fill(WorldTypes.Tile.LAND if layer == 0 else -1)
		cells.append(values)
	var profiles = PackedByteArray()
	profiles.resize(34 * 34)
	var visuals = TileVisuals.new()
	for coords in [Vector2i.ZERO, Vector2i(-1, -1), Vector2i(1048576, -1048576)]:
		var quiet = FoliageChunkBuilder.build(cells, coords, visuals, 42, profiles)
		check(quiet.grass.size() == quiet.count * FoliageChunkBuilder.INSTANCE_FLOATS,
			"the active meadow only allocates its two native grass masks")
		check(not quiet.grass.is_empty(), "short meadow grass remains present without decorations")
	# Put paving against the very first row from the preceding chunk.
	var paved = cells.duplicate(true)
	for x in range(1, WorldTypes.CHUNK_SIZE + 1):
		if x <= 16: paved[WorldTypes.Layer.PATH][x] = WorldTypes.Tile.DIRT_ROAD
		else: paved[WorldTypes.Layer.FLOOR][x] = WorldTypes.Tile.CLEAN_FLOOR
	var verge = FoliageChunkBuilder.build(paved, Vector2i.ZERO, visuals, 42, profiles).grass
	var first_row = INF
	for pos in range(11, verge.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
		first_row = minf(first_row, verge[pos] / FoliageChunkBuilder.GROUND_SCALE)
	check(first_row >= WorldTypes.CELL_SIZE and first_row < WorldTypes.CELL_SIZE * 2,
		"grass clears the projected lane and floor edges but still grows in the next row")
	var meadow: Image = load("res://asset/terrain/meadow.png").get_image()
	var dark = INF
	var bright = -INF
	var dark_point = Vector2i.ZERO
	var bright_point = Vector2i.ZERO
	# Compare sampled authored pigments against planting across a full native
	# patch, independently of the four labels chosen at lattice corners.
	for y in range(0, 256, 4):
		for x in range(0, 256, 4):
			var point = Vector2i(x, y)
			var source = visuals.meadow_pattern.source_pixel(point, 0)
			var value = meadow.get_pixelv(source * 2).get_luminance()
			if value < dark:
				dark = value
				dark_point = point
			if value > bright:
				bright = value
				bright_point = point
	check(visuals.meadow_pattern.cover(dark_point, 0) > visuals.meadow_pattern.cover(bright_point, 0) + 0.8,
		"painted grass patches receive denser planting while open clearings stay sparse")
	var contract = JSON.parse_string(FileAccess.get_file_as_string("res://asset/terrain/meadow-coordinates.json"))
	check(FileAccess.get_sha256("res://asset/terrain/meadow.png") == contract.source_sha256
		and FileAccess.get_sha256("res://asset/terrain/meadow-coordinates.png") == contract.output_sha256,
		"saved patch addresses match the current source pigments")
	var translated = 0
	for point in [Vector2i(-1, -129), Vector2i(33554431, -33554432), Vector2i(17, 31)]:
		for world_seed in [0, 99, 65535]:
			var coverage = visuals.meadow_pattern.cover(point, world_seed)
			check(coverage == visuals.meadow_pattern.cover(point, world_seed + 65536)
				and coverage == visuals.meadow_pattern.cover(point + Vector2i(65536, -65536), world_seed),
				"planting shares the shader's seed and phase across signed/distant coordinates")
			# Broad, flat pigment regions can legitimately agree inside one
			# source-sized window. Cover four joined tiles before judging repeat;
			# keep the same quarter-sample minimum at signed/distant locations.
			var different_pixels = 0
			for sy in range(0, 256, 8):
				for sx in range(0, 256, 8):
					var sample = point + Vector2i(sx, sy)
					different_pixels += int(absf(visuals.meadow_pattern.cover(sample, world_seed)
						- visuals.meadow_pattern.cover(sample + Vector2i(128, 0), world_seed)) > 0.05)
			translated += int(different_pixels >= 256)
			var window = visuals.meadow_pattern.cover_cells(point, 36, world_seed)
			for y in range(36):
				for x in range(36):
					check(is_equal_approx(window[y * 36 + x], visuals.meadow_pattern.cover((point + Vector2i(x, y)) * 8 + Vector2i(4, 4), world_seed)),
						"worker-local windows agree with individual samples across native lattice and world phase seams")
	check(translated == 9, "every signed/distant fixture changes at least a quarter of its planting samples after one source-sized translation")
	var ground = visuals.texture.get_image()
	var base_color = ground.get_pixelv(TerrainBlendAtlas.GRASS_KEY)
	var surface_mask = visuals.terrain_surface_mask.get_image()
	var receivers = 0
	for region: Rect2 in visuals._grass_masks:
		var mask: PackedByteArray = visuals._grass_masks[region]
		var side = int(region.size.x)
		for y in range(side):
			for x in range(side):
				if mask[y * side + x] == 0:
					continue
				var point = Vector2i(region.position) + Vector2i(x, y)
				check(ground.get_pixelv(point) == base_color, "only the meadow pigment receives procedural grass")
				check(surface_mask.get_pixelv(point).r > 0.99, "the ground mask agrees with the meadow receiver")
				receivers += 1
	check(receivers > 1000, "grass receivers cover interior and transition variants")
	var populations: Array[int] = []
	var clump_populations: Array[int] = []
	var variants: Array[int] = []
	variants.resize(2)
	variants.fill(0)
	var orientations: Array[PackedInt32Array] = []
	for variant in range(variants.size()):
		var bins = PackedInt32Array()
		bins.resize(8)
		orientations.append(bins)
	var maximum = 0
	for cy in range(-4, 4):
		for cx in range(-4, 4):
			var built = FoliageChunkBuilder.build(cells, Vector2i(cx, cy), visuals, 42, profiles)
			var buffer: PackedFloat32Array = built.grass
			check(buffer.size() == built.count * 16 and built.count <= FoliageChunkBuilder.MAX_GRASS_INSTANCES, "bounded packed instances per chunk")
			maximum = maxi(maximum, built.count)
			var bins = [0, 0, 0, 0]
			var clump_bins = PackedInt32Array()
			clump_bins.resize(64)
			for instance in range(built.count):
				var offset = instance * 16
				var root = Vector2(buffer[offset + 3], buffer[offset + 11] / FoliageChunkBuilder.GROUND_SCALE)
				check(root.x >= 0 and root.y >= 0 and root.x < 256 and root.y < 256, "roots remain in the owning chunk")
				var variant = int(buffer[offset + 15])
				if instance % 31 == 0:
					var cell = Vector2i(cx, cy) * WorldTypes.CHUNK_SIZE + Vector2i(root / 8.0)
					check(is_equal_approx(buffer[offset + 13], _patch_at(cell, 42, visuals.meadow_pattern)),
						"cached owner weights and neighbouring planting decisions share one signed patch field")
				check(variant >= 0 and variant < variants.size(), "every tuft selects an available silhouette")
				if variant >= 0 and variant < variants.size():
					variants[variant] += 1
					orientations[variant][mini(7, int(buffer[offset + 14] * 8.0))] += 1
				bins[int(root.y / 128) * 2 + int(root.x / 128)] += 1
				clump_bins[int(root.y / 32) * 8 + int(root.x / 32)] += 1
			populations.append_array(bins)
			clump_populations.append_array(Array(clump_bins))
	populations.sort()
	clump_populations.sort()
	var sparse = populations[populations.size() / 4]
	var dense = populations[populations.size() * 3 / 4]
	var clump_sparse = clump_populations[clump_populations.size() / 4]
	var clump_dense = clump_populations[clump_populations.size() * 3 / 4]
	check(sparse >= 12, "patches prevent entire meadow views from becoming bare")
	# The reference groups grass over a few cells, rather than entire screens.
	# Verify local density separately from broad-view coverage so both clumps
	# and clearings survive without forcing huge uniform planting fields.
	check(clump_sparse >= 1 and clump_dense > clump_sparse * 1.5,
		"local meadow patches have sparse areas and substantially denser clumps")
	check(variants[0] > 100 and variants[1] > 100, "round and thin source masks contribute to the meadow")
	for variant in range(variants.size()):
		check(Array(orientations[variant]).min() > 0,
			"every surviving silhouette spans the complete orientation range")
		if variants[variant] > 500:
			for count in orientations[variant]:
				check(absf(float(count) / variants[variant] - 0.125) < 0.055,
					"planting probability does not bias the selected population toward a few poses")
	for coords in [Vector2i.ZERO, Vector2i(-1, -1), Vector2i(1048576, -1048576)]:
		var first = FoliageChunkBuilder.build(cells, coords, visuals, 42, profiles)
		var repeat = FoliageChunkBuilder.build(cells, coords, visuals, 42, profiles)
		var other_seed = FoliageChunkBuilder.build(cells, coords, visuals, 43, profiles)
		check(first.grass == repeat.grass, "rebuilding negative or distant chunks preserves all roots and silhouettes")
		check(first.grass != other_seed.grass, "world seed changes planting composition")
	var mesh = GrassMeshBuilder.make_mesh()
	var arrays = mesh.surface_get_arrays(0)
	check(mesh.get_surface_count() == 1 and arrays[Mesh.ARRAY_VERTEX].size() == 4 and arrays[Mesh.ARRAY_INDEX].size() == 6,
		"the source billboard uses exactly two triangles per tuft")
	print("GRASS_COMPOSITION: view_sparse_quartile=", sparse, "; view_dense_quartile=", dense,
		"; clump_sparse_quartile=", clump_sparse, "; clump_dense_quartile=", clump_dense,
		"; variants=", variants, "; max_chunk=", maximum)
	print("GRASS_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

# A straight cut across the middle of the four-corner stencils. Roots
# alone aren't enough here. The tip must still land on the meadow.
func _check_grass_edge() -> void:
	var side = WorldTypes.CHUNK_SIZE
	var edge = side / 2
	var field = PackedFloat64Array()
	field.resize(side * side * 3)
	field.fill(1.0)
	for i in side * side: field[i * 3 + 2] = float(i % side) / (side - 1)
	var masks = []
	for y in range(side + 1):
		var ink = PackedByteArray()
		ink.resize(WorldTypes.CELL_PIXELS * WorldTypes.CELL_PIXELS)
		if y >= edge:
			ink.fill(255)
		if y == edge:
			for i in ink.size() / 2: ink[i] = 0
		for x in range(side + 1): masks.append(ink)
	var blades = ChunkMeshBuffer.grass_instances(Vector2i.ZERO, 81, 1.0, field, masks)
	var beach = float(edge * WorldTypes.CELL_SIZE)
	var closest = INF
	for i in range(0, blades.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
		var top = blades[i+11] / FoliageChunkBuilder.GROUND_SCALE - blades[i+5] / FoliageChunkBuilder.HEIGHT_SCALE
		closest = minf(closest, top - beach)
	check(closest >= -0.0001 and closest < 1.0, "short tips follow the beach contour without crossing it or leaving a bare strip")

static func _patch_at(cell: Vector2i, seed_value: int, meadow: MeadowPattern) -> float:
	var lattice = Vector2i(floori(float(cell.x) / FoliageChunkBuilder.PATCH_CELLS), floori(float(cell.y) / FoliageChunkBuilder.PATCH_CELLS))
	var fraction = Vector2(posmod(cell.x, FoliageChunkBuilder.PATCH_CELLS), posmod(cell.y, FoliageChunkBuilder.PATCH_CELLS)) / FoliageChunkBuilder.PATCH_CELLS
	fraction = fraction * fraction * (Vector2.ONE * 3.0 - fraction * 2.0)
	var top = lerpf(FoliageChunkBuilder._hash(lattice.x, lattice.y, seed_value + 9143) / 2147483647.0,
		FoliageChunkBuilder._hash(lattice.x + 1, lattice.y, seed_value + 9143) / 2147483647.0, fraction.x)
	var bottom = lerpf(FoliageChunkBuilder._hash(lattice.x, lattice.y + 1, seed_value + 9143) / 2147483647.0,
		FoliageChunkBuilder._hash(lattice.x + 1, lattice.y + 1, seed_value + 9143) / 2147483647.0, fraction.x)
	var painted = meadow.cover(cell * 8 + Vector2i(4, 4), seed_value)
	return lerpf(lerpf(top, bottom, fraction.y), painted, 0.7)
