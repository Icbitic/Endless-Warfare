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
	var document = SaveService.encode(first, {}, 99)
	check(SaveService.decode(JSON.parse_string(JSON.stringify(document))).error == OK, "JSON world snapshot validates")
	var bad = document.duplicate(true)
	bad.world.chunks.append(bad.world.chunks[0])
	check(SaveService.decode(bad).error != OK, "duplicate chunks rejected")
	bad = document.duplicate(true)
	bad.world.chunks[0].terrain[0] = first.content.count()
	check(SaveService.decode(bad).error != OK, "unknown terrain rejected")
	bad = document.duplicate(true)
	bad.version = 999
	check(SaveService.decode(bad).error != OK, "future save versions rejected")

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
		WorldCommands.place_tile(walkable, Vector2i(8, y), WorldTypes.Tile.WOODDEN_FENCE)
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error != OK, "intact fence line blocks navigation")
	walkable.set_cell(8, 8, WorldTypes.Layer.FENCE, -1)
	check(WorldCommands.place_tile(walkable, Vector2i(8, 8), WorldTypes.Tile.TILLED_SOIL) == OK and WorldCommands.place_tile(walkable, Vector2i(8, 8), WorldTypes.Tile.YOUNG_CROPS) == OK, "field soil and crops occupy separate saved layers")
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error == OK, "open fence gate and crop bed restore a navigable route")
	var restored_farm = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(walkable))))
	check(restored_farm.error == OK and restored_farm.world.snapshot() == walkable.snapshot(), "new farm IDs and fences round trip through saves")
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
	var restored_bridge = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(channel))))
	check(restored_bridge.error == OK and restored_bridge.world.snapshot() == channel.snapshot() and restored_bridge.world.is_walkable(Vector2i(7, 8)), "bridge ID, water and navigation survive save round trip")
	channel.set_cell(7, 8, 1, -1)
	check(bridge_nav.find_path(Vector2i(2, 8), Vector2i(13, 8)).error != OK, "removing a deck section invalidates navigation")
	for y in range(16):
		WorldCommands.place_tile(walkable, Vector2i(8, y), WorldTypes.Tile.BLACK_WALL)
	check(nav.find_path(Vector2i(0, 8), Vector2i(15, 8)).error != OK, "terrain edits invalidate path cache")
	world.set_cell(0, 0, 0, 0)
	nav.bind_world(world)
	check(nav.find_path(Vector2i.ZERO, Vector2i(4095, 4095)).error == ERR_OUT_OF_MEMORY, "path search has a hard memory budget")

	var session = GameSession.new()
	root.add_child(session)
	session.replace_world(first, 0)
	check(session.enqueue_command({"type": "pause", "paused": true}, 2, 1) == ERR_UNAUTHORIZED, "pause is host only")
	check(session.enqueue_command({"type": "pause", "paused": true, "position": null}, 1, 2) == ERR_INVALID_PARAMETER, "extraneous malformed command fields rejected")
	check(session.enqueue_command({"type": "place_tile", "position": [-1, 0], "tile": 0}, 2, 2) == ERR_INVALID_PARAMETER, "invalid peer command rejected")
	check(session.enqueue_command({"type": "place_tile", "position": [0, 0], "tile": 0}, 2, 3) == OK, "cooperative editing accepted")
	session.step()
	check(first.get_cell(0, 0, 0) == 0 and session.tick == 1, "commands applied on fixed tick")

	var directory = "user://legacy-test-" + str(OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(directory)
	var terrain = []
	for x in range(16):
		var column = []
		column.resize(16)
		column.fill(0)
		terrain.append(column)
	var legacy = {"0": {"filename": "res://game_world/Map.tscn", "chunks_data": {"map_size": 16, "terrian": terrain, "objects": {"(2, 3, 5)": 11}}}}
	var file = FileAccess.open(directory.path_join("saven.ews"), FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	var migrated = LegacySaveImporter.import_game(directory)
	check(migrated.error == OK and migrated.world.get_cell(2, 3, 5) == 11, "legacy save imported as data")
	DirAccess.remove_absolute(directory.path_join("saven.ews"))
	DirAccess.remove_absolute(directory)

	var started = Time.get_ticks_msec()
	var large = WorldData.new(512, 12345)
	TerrainGenerator.new().generate(large)
	print("BENCHMARK: 512x512 generated in ", Time.get_ticks_msec() - started, " ms; ", large.chunks.size(), " chunks; terrain storage <= ", large.chunks.size() * 32 * 32 * 4, " bytes")
	print("CORE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
