extends SceneTree

var failures = 0
var change_batches: Array = []

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("CORE: " + message)

func _run():
	var world = WorldData.new(4096, 7)
	check(world.chunks.is_empty(), "empty world allocates no terrain chunks")
	world.set_cell(4095, 4095, 0, 0)
	check(world.chunks.size() == 1, "one edit allocates one chunk")
	check(world.get_cell(4096, 0, 0) == -1, "out of bounds read")
	world.cells_changed.connect(func(positions): change_batches.append(positions))
	world.begin_batch()
	world.set_cell(31, 31, 0, 0)
	world.set_cell(32, 31, 0, 0)
	world.set_cell(31, 31, 0, 1)
	world.end_batch()
	check(change_batches.size() == 1 and change_batches[0].size() == 2, "batch notifications coalesce")
	check(world.set_cell(5, 5, 0, WorldTypes.Tile.TREE) == ERR_INVALID_PARAMETER, "catalog enforces layers")

	var first: WorldData = IslandFixture.create(42).world
	var second: WorldData = IslandFixture.create(42).world
	var different: WorldData = IslandFixture.create(43).world
	check(first.snapshot() == second.snapshot(), "seeded generation is reproducible")
	check(first.snapshot() != different.snapshot(), "seed affects generation")
	var record = ChunkCodec.encode(first.chunks.values()[0])
	var decoded = ChunkCodec.decode(record)
	check(decoded != null and decoded.terrain == first.chunks.values()[0].terrain and decoded.objects == first.chunks.values()[0].objects, "network chunk round trip retains terrain and overlays")
	var context := WorldChunkData.new()
	context.tradition = BuiltinContent.REGIONAL_MUSIC.size()
	for furnished in [false, true]:
		if furnished: context.decorate(3, 1, 1)
		var loaded := ChunkCodec.decode(ChunkCodec.encode(context))
		check(loaded != null and loaded.tradition == context.tradition and loaded.settlement == context.settlement,
				"the final regional ID survives with or without an interior")
		check(ChunkCodec.copy_with_edits(loaded, Vector2i.ZERO, {"0:1:2": WorldTypes.Tile.CLEAN_FLOOR}).tradition == context.tradition,
				"rebuilding a floor does not change the archipelago")
	context.tradition += 1
	check(ChunkCodec.decode(ChunkCodec.encode(context)) == null, "reject unknown archipelago traditions")
	var sparse := WorldChunkData.new()
	sparse.terrain[-1] = WorldTypes.Tile.TREE
	check(ChunkCodec.decode(ChunkCodec.encode(sparse)) == null, "a tree cannot occupy the last ground cell")
	sparse.terrain[-1] = WorldTypes.Tile.LAND
	for plane in range(1, WorldTypes.LAYER_COUNT):
		var corner := Vector3i(31, 31, plane)
		sparse.objects[corner] = WorldTypes.Tile.LAND
		check(ChunkCodec.decode(ChunkCodec.encode(sparse)) == null, "validate a lone last entry on plane %d" % plane)
		sparse.objects.erase(corner)
	sparse.water_bodies[-1] = 255
	check(ChunkCodec.decode(ChunkCodec.encode(sparse)) == null, "reject unknown water bodies")
	sparse.water_bodies[-1] = 0
	sparse.elevation.resize(ChunkCodec.CELLS)
	sparse.elevation[-1] = NAN
	check(ChunkCodec.decode(ChunkCodec.encode(sparse)) == null, "reject non-finite terrain")
	var bad = record.duplicate()
	bad.hash = "invalid"
	check(ChunkCodec.decode(bad) == null, "corrupt chunk rejected")
	bad = record.duplicate()
	bad.size = ChunkCodec.MAX_RAW + 1
	check(ChunkCodec.decode(bad) == null, "oversized allocation rejected before decompression")
	var tiles = WorldData.new(16, 1)
	var catalog = tiles.content
	var tile = WorldTypes.Tile
	var layer = WorldTypes.Layer
	check(tiles.set_cell(5, 8, layer.TERRAIN, tile.MUD) == OK and catalog.has_flag(tile.MUD, ContentCatalog.Flag.WALKABLE), "natural mud is walkable terrain")
	check(tiles.set_cell(5, 8, layer.FLOOR, tile.CLEAN_FLOOR) == OK, "mud supports floor overlays")
	check(tiles.set_cell(5, 8, layer.TERRAIN, tile.MUD) == OK and tiles.get_cell(5, 8, layer.FLOOR) == tile.CLEAN_FLOOR, "terrain fixture mutation preserves overlays")
	tiles.set_cell(8, 8, layer.TERRAIN, tile.LAND)
	check(tiles.set_cell(8, 8, layer.FENCE, tile.FENCE) == OK and catalog.has_flag(tile.FENCE, ContentCatalog.Flag.BLOCKS_MOVEMENT), "a fence blocks movement")
	check(tiles.set_cell(8, 8, layer.FENCE, -1) == OK and not tiles.has_cell(8, 8, layer.FENCE), "removing a fence clears its cell")
	check(tiles.set_cell(8, 8, catalog.layer_for(tile.TILLED_SOIL), tile.TILLED_SOIL) == OK and tiles.set_cell(8, 8, catalog.layer_for(tile.YOUNG_CROPS), tile.YOUNG_CROPS) == OK, "field soil and crops occupy distinct layers")
	tiles.set_cell(7, 8, layer.TERRAIN, tile.WATER)
	check(tiles.set_cell(7, 8, layer.PATH, tile.BRIDGE) == OK and catalog.has_flag(tile.BRIDGE, ContentCatalog.Flag.SPANS_WATER), "bridge deck occupies the path layer")
	check(tiles.set_cell(7, 8, layer.PATH, -1) == OK and tiles.get_cell(7, 8, layer.TERRAIN) == tile.WATER, "removing a bridge leaves water underneath")

	var session = GameSession.new()
	root.add_child(session)
	check(session.request_command({"type": "place_tile", "position": [0, 0], "tile": WorldTypes.Tile.CLEAN_FLOOR}) == ERR_UNAVAILABLE, "disconnected client cannot authoritatively edit terrain")
	session.queue_free()
	var started = Time.get_ticks_msec()
	var large: WorldData = IslandFixture.create(12345).world
	print("BENCHMARK: production island generated in ", Time.get_ticks_msec() - started, " ms; ", large.chunks.size(), " chunks; terrain storage <= ", large.chunks.size() * 32 * 32 * 4, " bytes")
	print("CORE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
