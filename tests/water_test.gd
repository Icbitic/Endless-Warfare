extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("WATER: " + message)

func _initialize() -> void:
	var world = WorldData.new(64, 37)
	for cy in range(2):
		for cx in range(2):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			chunk.elevation.fill(-64.0)
			world.chunks[Vector2i(cx, cy)] = chunk
	var context = TerrainGenerationContext.new(64, 37, TerrainGenerationProfile.new())
	for y in range(5, 59):
		for x in range(5, 48):
			if not Rect2i(22, 26, 14, 14).has_point(Vector2i(x, y)):
				context.land[y * 64 + x] = 1
	# Exercise complete-basin classification before any region is extracted.
	TerrainDecorationPipeline.new()._materialize(world, context)
	for coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		# Materialization publishes fresh terrain chunks; authoritative depth
		# is normally supplied by the geometry assembly stage afterwards.
		chunk.elevation.resize(1024)
		chunk.elevation.fill(-64.0)
		for index in range(1024):
			if chunk.terrain[index] != WorldTypes.Tile.WATER:
				chunk.elevation[index] = 4.0
			elif chunk.water_bodies[index] == WorldTypes.WaterBody.POND:
				chunk.elevation[index] = -2.0
	check(world.chunks[Vector2i.ZERO].water_bodies[28 * 32 + 25] == WorldTypes.WaterBody.POND, "enclosed basin is a pond")
	check(world.chunks[Vector2i.ZERO].water_bodies[2 * 32 + 25] == WorldTypes.WaterBody.OCEAN, "exterior water remains ocean")
	var copy = world.capture_region(Vector2i.ZERO)
	var encoded = ChunkCodec.encode(world.chunks[Vector2i.ZERO])
	var decoded = ChunkCodec.decode(encoded)
	check(decoded != null and decoded.water_bodies == world.chunks[Vector2i.ZERO].water_bodies, "streamed chunks preserve basin identity")
	world.chunks[Vector2i.ZERO].water_bodies[28 * 32 + 25] = WorldTypes.WaterBody.OCEAN
	check(copy.chunks[Vector2i.ZERO].water_bodies[28 * 32 + 25] == WorldTypes.WaterBody.POND, "worker snapshot owns its basin metadata")
	_check_region_copy(copy)
	check(ChunkCodec.copy_with_edits(copy.chunks[Vector2i.ZERO], Vector2i.ZERO, {}).water_bodies == copy.chunks[Vector2i.ZERO].water_bodies, "authoritative edits preserve basin metadata")
	var bad = WorldChunkData.new()
	bad.water_bodies[0] = 2
	check(ChunkCodec.decode(ChunkCodec.encode(bad)) == null, "unknown basin identities are rejected at the network boundary")
	var started = Time.get_ticks_usec()
	var kernel = TerrainKernel.new()
	var first_fields = WaterSurfaceBuilder.build(copy, Vector2i.ZERO, kernel)
	var right_fields = WaterSurfaceBuilder.build(copy, Vector2i.RIGHT, kernel)
	var down_fields = WaterSurfaceBuilder.build(copy, Vector2i.DOWN, kernel)
	var first = first_fields.surface
	var right = right_fields.surface
	var down = down_fields.surface
	check(first.size() == 34 * 34 * 4, "water fields have a fixed bounded allocation")
	check(first_fields.coast.size() == first.size(), "coastal character uses one additional bounded RGBA field")
	check(first_fields.seabed.size() == 33 * 33, "rounded seabed keys have a fixed one-byte display-tile allocation")
	var same = true
	for index in range(34):
		for overlap in range(2):
			same = same and _texel(first, 32 + overlap, index) == _texel(right, overlap, index)
			same = same and _texel(first, index, 32 + overlap) == _texel(down, index, overlap)
			same = same and _texel(first_fields.coast, 32 + overlap, index) == _texel(right_fields.coast, overlap, index)
			same = same and _texel(first_fields.coast, index, 32 + overlap) == _texel(down_fields.coast, index, overlap)
	check(same, "both shared borders agree across horizontal and vertical chunk seams")
	for index in range(33):
		same = same and first_fields.seabed[index * 33 + 32] == right_fields.seabed[index * 33]
		same = same and first_fields.seabed[32 * 33 + index] == down_fields.seabed[index]
	check(same, "rounded seabed tile keys share identical horizontal and vertical borders")
	var pond = _texel(first, 26, 29)
	var sea = _texel(right, 25, 20)
	check(pond[2] == 255 and sea[2] == 0, "pond and ocean styling survives partial chunk residency")
	check(absf(pow(pond[0] / 255.0, 2.0) * 128.0 - 2.0) < 0.15, "shallow depth uses the authoritative elevation")
	check(absf(pow(sea[0] / 255.0, 2.0) * 128.0 - 64.0) < 0.6, "deep water preserves authoritative depth")
	check(_texel(first, 6, 16)[1] < 128 and _texel(first, 2, 16)[1] > 128, "shore distance distinguishes inland and water")
	check(absf((_texel(first, 6, 16)[1] / 255.0 - 0.5) * 224.0 + 4.0) < 0.5, "a bank-cell center lies half a cell inland from the shoreline")
	check(_texel(first, 22, 30)[2] == 255 and _texel(first, 6, 16)[2] == 0, "nearest basin identity extends inland without turning ocean beaches into pond banks")
	var windward = _texel(right_fields.coast, 18, 20)
	var leeward = _texel(first_fields.coast, 4, 20)
	check(windward[0] > 240 and leeward[0] < 15, "coastal normals face outward on opposite sides of the island")
	var repeat = WaterSurfaceBuilder.build(copy.capture_region(Vector2i.ZERO), Vector2i.ZERO, kernel)
	check(repeat.surface == first and repeat.coast == first_fields.coast and repeat.seabed == first_fields.seabed, "worker snapshots produce identical water fields independent of build order")
	for y in range(5, 26):
		copy.set_cell(47, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.SAND)
	var sandy = WaterSurfaceBuilder.build(copy, Vector2i.RIGHT, kernel)
	check(sandy.seabed == right_fields.seabed, "changing dry bank materials cannot recolour submerged tile materials")
	check(_texel(sandy.coast, 16, 20)[3] > 0 and _texel(sandy.coast, 18, 20)[3] == windward[3], "sand receivers stay local instead of projecting bank materials into the seabed")
	check(_texel(first, 6, 16)[0] > 170, "bank depth comes from adjacent water instead of inventing a zero-depth shelf")
	check(kernel.water_fields(Vector2i.ZERO, [{"coords": Vector2i.ZERO}]).is_empty(), "native water fields reject incomplete inputs")
	check(kernel.seabed_tiles(PackedByteArray(), PackedFloat32Array(), PackedByteArray()).is_empty(), "native seabed batches reject incorrect buffer sizes")
	_check_finite_survey(kernel)
	_check_production_basins()
	print("WATER_COAST: windward=", windward, "; leeward=", leeward)
	print("WATER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; six field_pairs_ms=", (Time.get_ticks_usec() - started) / 1000.0)
	quit(0 if failures == 0 else 1)

func _texel(data: PackedByteArray, x: int, y: int) -> PackedByteArray:
	return data.slice((y * 34 + x) * 4, (y * 34 + x + 1) * 4)

func _check_region_copy(source: WorldData) -> void:
	var bounds = Rect2i(0, 0, 96, 96)
	var heights = PackedFloat32Array()
	heights.resize(96 * 96)
	heights.fill(-64.0)
	var features = PackedInt32Array()
	features.resize(96 * 96)
	features.fill(0) # No coarse island ID covers this enclosed basin.
	var source_heights = PackedFloat32Array()
	for y in range(64):
		for x in range(64):
			source_heights.append(source.elevation_at(Vector2i(x, y)))
	var offset = Vector2i(7, 11) # Island sampling bounds need not align to chunks.
	var kernel = TerrainKernel.new()
	var ocean = kernel.ocean_grid(Vector2i.ONE * 64, kernel.land_mask(source_heights))
	var composed = kernel.compose_island_grid(bounds.position, bounds.size, heights, features, Rect2i(offset, Vector2i.ONE * 64), 7, source_heights, ocean)
	var chunks = TerrainRegionAssembler.from_heights(bounds, composed.heights)
	TerrainRegionAssembler.copy_island(chunks, {"chunks": source.chunks}, {"bounds": Rect2i(offset, Vector2i.ONE * 64), "code": 7}, bounds, composed.features)
	var same = true
	for y in range(64):
		for x in range(64):
			var cell = Vector2i(x, y)
			var point = cell + offset
			var coords = WorldData.chunk_at(point)
			var local = point - coords * 32
			var source_coords = WorldData.chunk_at(cell)
			var source_local = cell - source_coords * 32
			same = same and chunks[coords].water_bodies[local.y * 32 + local.x] == source.chunks[source_coords].water_bodies[source_local.y * 32 + source_local.x]
			same = same and chunks[coords].terrain[local.y * 32 + local.x] == source.get_cell(x, y, 0)
	check(same, "unaligned storage assembly preserves every terrain and pond cell")

func _check_finite_survey(kernel: TerrainKernel) -> void:
	# A lone island needn't allocate a single chunk for its surrounding sea.
	var world = WorldData.new(129, 37)
	var blank = world.snapshot()
	var grid = PackedFloat32Array()
	grid.resize(world.map_size * world.map_size)
	for y in range(world.map_size):
		for x in range(world.map_size): grid[y*world.map_size+x] = -x
	world.island_survey = grid
	var center = WaterSurfaceBuilder.build(world.capture_region(Vector2i(1,1)),Vector2i(1,1),kernel)
	var east = WaterSurfaceBuilder.build(world.capture_region(Vector2i(2,1)),Vector2i(2,1),kernel)
	var edge = WaterSurfaceBuilder.build(world.capture_region(Vector2i.ZERO),Vector2i.ZERO,kernel)
	check(_texel(center.surface,33,17) == _texel(east.surface,1,17), "unchunked seabed agrees across adjacent halos")
	check(_texel(edge.surface,0,17)[0] == 255 and _texel(edge.surface,1,17)[0] == 255, "finite chart joins offshore depth on both sides of its edge")
	var d = pow(_texel(east.surface,1,17)[0] / 255.0,2.0) * 128.0
	check(absf(d-64.0) < 0.6, "sparse native water retains the surveyed channel")
	for stride in [1, 2, 4]:
		var raster = kernel.overview_raster(Vector2i(64,48),Vector2i(2,1),stride,[],{},[],grid,false)
		for i in range(2):
			var depth = (0.5-raster.fields[i].a) * 512.0
			check(absf(depth - (64+i*stride)) < 0.001, "overview samples survey at the requested spacing")
	check(world.snapshot() == blank and world.chunks.is_empty(), "finite survey creates no saved terrain or placeholder chunks")
	check(kernel.water_fields(Vector2i.ZERO,[],PackedFloat32Array([0,0])).is_empty(),"reject a malformed survey")

	# On a uniform surveyed shoal, depth follows the shore through two
	# equal-radius samples even though the distances to the frame differ.
	var side = 257
	var levels = PackedFloat32Array()
	levels.resize(side*side)
	levels.fill(-2.0)
	for x in range(32,129):
		for y in range(64,193):
			if x == 32 or x == 128 or y == 64 or y == 192: levels[y*side+x] = 3.0
	var initial = levels.duplicate()
	var shelf := kernel.island_shelf(levels)
	check(shelf.size() == levels.size() and levels == initial, "shelf is a separate display field")
	check(shelf[128*side+68] == -2.0 and shelf[128*side+128] == 3.0, "shelf leaves lakes and land intact")
	check(shelf[128*side+142] == -2.0 and shelf[128*side+220] == -128.0, "retain true surf, join open sea offshore")
	var shoulder = shelf[128*side+153]
	check(shoulder == shelf[39*side+80] and shoulder < -2.0 and shoulder > -128.0, "follow the coast at equal reach")
	check(kernel.island_shelf(PackedFloat32Array([1,0,0])).is_empty(),"no shelf for malformed surveys")

func _check_production_basins() -> void:
	# Compare complete-island truth with actual streamed, chunk-aligned regions.
	# A basin may cross both coarse feature-ID boundaries and storage borders.
	var fixture = IslandFixture.create(99)
	check(fixture.world.island_survey == fixture.heights, "generated finite map retains the raw survey")
	check(fixture.world.island_shelf.size() == fixture.heights.size() and
		fixture.world.capture_region(Vector2i.ZERO).water_survey() == fixture.world.island_shelf,
		"walking and overview workers read the same finished shelf")
	var expected = {}
	var regions = {}
	for coords in fixture.world.chunks:
		var chunk: WorldChunkData = fixture.world.chunks[coords]
		for index in range(1024):
			if chunk.water_bodies[index] != WorldTypes.WaterBody.POND:
				continue
			var local = coords * 32 + Vector2i(index % 32, index / 32)
			var point = fixture.recipe.bounds.position + local
			expected[point] = fixture.heights[local.y * fixture.world.map_size + local.x]
			regions[ProceduralTerrain.region_at(point)] = true
	var same = true
	var checked = 0
	for region in regions:
		var generated = OceanTerrain.generate_region(region, 99, TerrainGenerationProfile.new(), fixture.world.content)
		for point in expected:
			if ProceduralTerrain.region_at(point) != region:
				continue
			var chunk: WorldChunkData = generated.chunks[WorldData.chunk_at(point)]
			var local = point - WorldData.chunk_at(point) * 32
			var index = local.y * 32 + local.x
			same = same and chunk.water_bodies[index] == WorldTypes.WaterBody.POND and chunk.terrain[index] == WorldTypes.Tile.WATER
			same = same and absf(chunk.elevation[index] - expected[point]) < 0.0001
			checked += 1
	check(checked > 20 and same, "every generated basin cell retains its identity and depth through storage assembly")
	print("WATER_BASINS: verified_cells=", checked, "; regions=", regions.size())
