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

	var first = WorldData.new(64, 42)
	var second = WorldData.new(64, 42)
	var different = WorldData.new(64, 43)
	TerrainGenerator.new().generate(first)
	TerrainGenerator.new().generate(second)
	TerrainGenerator.new().generate(different)
	check(first.snapshot() == second.snapshot(), "seeded generation is reproducible")
	check(first.snapshot() != different.snapshot(), "seed affects generation")
	var record = ChunkCodec.encode(first.chunks.values()[0])
	var decoded = ChunkCodec.decode(record)
	check(decoded != null and decoded.terrain == first.chunks.values()[0].terrain and decoded.objects == first.chunks.values()[0].objects, "network chunk round trip retains terrain and overlays")
	var bad = record.duplicate()
	bad.hash = "invalid"
	check(ChunkCodec.decode(bad) == null, "corrupt chunk rejected")
	bad = record.duplicate()
	bad.size = ChunkCodec.MAX_RAW + 1
	check(ChunkCodec.decode(bad) == null, "oversized allocation rejected before decompression")
	var walkable = WorldData.new(16, 1)
	walkable.notifications_enabled = false
	for x in range(16):
		for y in range(16):
			walkable.set_cell(x, y, 0, 0)
	walkable.notifications_enabled = true
	check(WorldCommands.place_tile(walkable, Vector2i(5, 8), WorldTypes.Tile.MUD) == OK and walkable.is_walkable(Vector2i(5, 8)), "natural mud is walkable terrain")
	check(WorldCommands.place_tile(walkable, Vector2i(5, 8), WorldTypes.Tile.CLEAN_FLOOR) == OK, "mud supports floor overlays")
	check(WorldCommands.place_tile(walkable, Vector2i(5, 8), WorldTypes.Tile.MUD) == OK and walkable.get_cell(5, 8, 2) == WorldTypes.Tile.CLEAN_FLOOR, "painting mud preserves supported objects")
	var nav = WorldPathfinder.new()
	nav.bind_world(walkable)
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error == OK, "initial route")
	for y in range(16):
		WorldCommands.place_tile(walkable, Vector2i(8, y), WorldTypes.Tile.FENCE)
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error != OK, "intact fence line blocks navigation")
	walkable.set_cell(8, 8, WorldTypes.Layer.FENCE, -1)
	check(WorldCommands.place_tile(walkable, Vector2i(8, 8), WorldTypes.Tile.TILLED_SOIL) == OK and WorldCommands.place_tile(walkable, Vector2i(8, 8), WorldTypes.Tile.YOUNG_CROPS) == OK, "field soil and crops occupy separate saved layers")
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error == OK, "open fence gate and crop bed restore a navigable route")
	var channel = WorldData.new(16, 1)
	channel.notifications_enabled = false
	for y in range(16):
		for x in range(16):
			channel.set_cell(x, y, 0, WorldTypes.Tile.WATER if x in [7, 8] else WorldTypes.Tile.LAND)
	var bridge_nav = WorldPathfinder.new()
	bridge_nav.bind_world(channel)
	check(bridge_nav.find_path(Vector2i(2, 8), Vector2i(13, 8)).error != OK, "water divides land navigation")
	check(WorldCommands.place_tile(channel, Vector2i(7, 8), WorldTypes.Tile.DIRT_ROAD) == ERR_CANT_CREATE, "ordinary roads cannot make water walkable")
	channel.notifications_enabled = true
	for x in range(6, 10):
		check(WorldCommands.place_tile(channel, Vector2i(x, 8), WorldTypes.Tile.BRIDGE) == OK, "bridge overlay can occupy land and bridgeable water")
	check(bridge_nav.find_path(Vector2i(2, 8), Vector2i(13, 8)).error == OK and not channel.is_walkable(Vector2i(7, 7)), "bridge deck connects banks while surrounding water remains blocked")
	channel.set_cell(7, 8, 1, -1)
	check(bridge_nav.find_path(Vector2i(2, 8), Vector2i(13, 8)).error != OK, "removing a deck section invalidates navigation")
	for y in range(16):
		WorldCommands.place_tile(walkable, Vector2i(8, y), WorldTypes.Tile.WALL)
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error != OK, "terrain edits invalidate path cache")
	world.set_cell(0, 0, 0, 0)
	nav.bind_world(world)
	check(nav.find_path(Vector2i.ZERO, Vector2i(4095, 4095)).error == ERR_OUT_OF_MEMORY, "path search has a hard memory budget")

	var session = GameSession.new()
	root.add_child(session)
	check(session.request_command({"type": "place_tile", "position": [0, 0], "tile": WorldTypes.Tile.CLEAN_FLOOR}) == ERR_UNAVAILABLE, "disconnected client cannot authoritatively edit terrain")
	session.queue_free()
	var started = Time.get_ticks_msec()
	var large = WorldData.new(512, 12345)
	TerrainGenerator.new().generate(large)
	print("BENCHMARK: 512x512 generated in ", Time.get_ticks_msec() - started, " ms; ", large.chunks.size(), " chunks; terrain storage <= ", large.chunks.size() * 32 * 32 * 4, " bytes")
	print("CORE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
