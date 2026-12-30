extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("WATER: " + message)

func _intakes() -> void:
	const Details = preload("res://core/rendering/settlement_details.gd")
	const Art = preload("res://core/world/settlement_art.gd")
	const SIDE = WorldTypes.CHUNK_SIZE
	const L = WorldTypes.Layer
	const T = WorldTypes.Tile
	for i in Art.FLOW_STEPS.size():
		var world := WorldData.new(64, 37)
		for key in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			var chunk := WorldChunkData.new()
			chunk.terrain.fill(T.LAND)
			world.install_chunk(key, chunk)
		var step: Vector2i = Art.FLOW_STEPS[i]
		var root := Vector2i(31,31) - step.min(Vector2i.ZERO)
		var p := root + step
		var piece: WorldChunkData = world.chunks[WorldData.chunk_at(root)]
		var index := posmod(root.y, SIDE) * SIDE + posmod(root.x, SIDE)
		piece.decorate(index, Art.Finish.NONE, Art.exterior_id("sluice" if i%2 else "mill-wheel"))
		check(Art.water_outlet(world,root) == -1, "a dry gate has no wake")
		world.set_cell(p.x,p.y,L.TERRAIN,T.WATER)
		var kernel := RenderKernel.new()
		for key in [WorldData.chunk_at(p), WorldData.chunk_at(root)]:
			var surface: PackedByteArray = WaterSurfaceBuilder.build(world, key, kernel).surface
			var expected := surface.duplicate()
			var pixel: Vector2i = p - key * SIDE + Vector2i.ONE
			var at := (pixel.y * 34 + pixel.x) * 4 + 3
			check(expected[at] == 0, "unused marks start clear")
			expected[at] = i + 1
			Details.new(world,key).stamp_outlets(world,key * SIDE,surface)
			check(surface == expected, "both sides stamp only one water byte in direction %s" % step)
		world.set_cell(root.x,root.y,L.WALL,T.WALL)
		check(Art.water_outlet(world,root) == -1, "a wall at the intake blocks the flow")

func _initialize() -> void:
	_intakes()
	var world = WorldData.new(64, 37)
	for cy in range(2):
		for cx in range(2):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			chunk.elevation.fill(-64.0)
			world.chunks[Vector2i(cx, cy)] = chunk
	for y in range(5,59):
		for x in range(5,48):
			var chunk = world.chunks[WorldData.chunk_at(Vector2i(x,y))]
			var i = (y%32)*32+x%32
			if Rect2i(22,26,14,14).has_point(Vector2i(x,y)):
				chunk.water_bodies[i] = WorldTypes.WaterBody.POND
			else:
				chunk.terrain[i] = WorldTypes.Tile.LAND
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
	check(ChunkCodec.copy_with_edits(copy.chunks[Vector2i.ZERO], Vector2i.ZERO, {}).water_bodies == copy.chunks[Vector2i.ZERO].water_bodies, "authoritative edits preserve basin metadata")
	var bad = WorldChunkData.new()
	bad.water_bodies[0] = 2
	check(ChunkCodec.decode(ChunkCodec.encode(bad)) == null, "unknown basin identities are rejected at the network boundary")
	var started = Time.get_ticks_usec()
	var kernel = RenderKernel.new()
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
	print("WATER_COAST: windward=", windward, "; leeward=", leeward)
	print("WATER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; six field_pairs_ms=", (Time.get_ticks_usec() - started) / 1000.0)
	quit(0 if failures == 0 else 1)

func _texel(data: PackedByteArray, x: int, y: int) -> PackedByteArray:
	return data.slice((y * 34 + x) * 4, (y * 34 + x + 1) * 4)

func _check_finite_survey(kernel: RenderKernel) -> void:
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
		var raster = kernel.overview_raster(Vector2i(64,48),Vector2i(2,1),stride,[],{},PackedByteArray(),grid,false)
		for i in range(2):
			var depth = (0.5-raster.fields[i].a) * 512.0
			check(absf(depth - (64+i*stride)) < 0.001, "overview samples survey at the requested spacing")
	check(world.snapshot() == blank and world.chunks.is_empty(), "finite survey creates no saved terrain or placeholder chunks")
	check(kernel.water_fields(Vector2i.ZERO,[],PackedFloat32Array([0,0])).is_empty(),"reject a malformed survey")
