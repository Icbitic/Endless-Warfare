extends SceneTree

var session: GameSession
var mode: String
var failures = 0
var received_rejection = false

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("NETWORK: " + message)

func _run():
	var args = OS.get_cmdline_user_args()
	mode = args[0]
	var port = int(args[1])
	var main = Node.new()
	main.name = "Main"
	root.add_child(main)
	session = GameSession.new()
	session.name = "Session"
	main.add_child(session)
	session.command_finished.connect(func(_actor, _sequence, error):
		if error == ERR_UNAUTHORIZED:
			received_rejection = true)
	if mode == "host":
		await session.new_world(256, 12345)
		WorldCommands.place_tile(session.world, Vector2i(128, 128), WorldTypes.Tile.LAND)
		WorldCommands.place_tile(session.world, Vector2i(128, 128), WorldTypes.Tile.TREE)
		var bridge_cell = _bridge_cell(session.world)
		var sand_cell = _sand_cell(session.world)
		check(sand_cell.x >= 0, "host fixture contains clear sandy beaches")
		check(bridge_cell != Vector2i(-1, -1), "host fixture contains generated island bridges")
		session.world.set_cell(bridge_cell.x, bridge_cell.y, WorldTypes.Layer.PATH, -1)
		check(session.network.host(port) == OK, "host bind")
		print("HOST_READY")
		for _i in range(300):
			await create_timer(0.05).timeout
			if session.world.get_cell(128, 128, WorldTypes.Layer.PATH) == WorldTypes.Tile.DIRT_ROAD and session.world.get_cell(bridge_cell.x, bridge_cell.y, 1) == WorldTypes.Tile.BRIDGE and session.world.get_cell(sand_cell.x, sand_cell.y, 0) == WorldTypes.Tile.WET_SAND:
				print("HOST_EDIT_RECEIVED")
				break
		check(session.world.get_cell(128, 128, WorldTypes.Layer.PATH) == WorldTypes.Tile.DIRT_ROAD, "client intent applied on host")
		check(session.world.get_cell(bridge_cell.x, bridge_cell.y, 1) == WorldTypes.Tile.BRIDGE and session.world.is_walkable(bridge_cell), "client bridge repair becomes an authoritative walkable deck")
		check(session.world.get_cell(sand_cell.x, sand_cell.y, 0) == WorldTypes.Tile.WET_SAND, "client sand edit becomes authoritative terrain")
		await create_timer(5.0).timeout
	elif mode == "client" or mode == "late":
		check(session.network.join_game("127.0.0.1", port) == OK, "client connect")
		for _i in range(200):
			await create_timer(0.05).timeout
			if session.network.ready_for_commands:
				break
		check(session.network.ready_for_commands, "snapshot completes")
		if session.world:
			check(session.world.world_seed == 12345, "seed synchronized")
			check(session.world.get_cell(128, 128, WorldTypes.Layer.PLANT) == WorldTypes.Tile.TREE, "objects synchronized")
			# Fixture generation here is test-only; production clients receive cells.
			var expected = WorldData.new(256, 12345)
			TerrainGenerator.new().generate(expected)
			var bridge_cell = _bridge_cell(expected)
			var sand_cell = _sand_cell(expected)
			if mode == "client":
				check(not session.world.is_walkable(bridge_cell), "snapshot preserves a missing bridge section as blocked water")
				session.request_command({"type": "place_tile", "position": [bridge_cell.x, bridge_cell.y], "tile": WorldTypes.Tile.BRIDGE})
				session.request_command({"type": "place_tile", "position": [sand_cell.x, sand_cell.y], "tile": WorldTypes.Tile.WET_SAND})
				session.request_command({"type": "place_tile", "position": [128, 128], "tile": WorldTypes.Tile.DIRT_ROAD})
				session.request_command({"type": "pause", "paused": true})
				await create_timer(0.5).timeout
				check(received_rejection and not session.paused, "client cannot change host pause authority")
			check(session.world.get_cell(128, 128, WorldTypes.Layer.PATH) == WorldTypes.Tile.DIRT_ROAD, "authoritative edit replicated to " + mode)
			# Compare the entire transferred landscape rather than one edited tile.
			# This expected model is only a test fixture; production clients never
			# generate maps locally or run authoritative simulation.
			WorldCommands.place_tile(expected, Vector2i(128, 128), WorldTypes.Tile.LAND)
			WorldCommands.place_tile(expected, Vector2i(128, 128), WorldTypes.Tile.TREE)
			# Mirror removal and repair, including sparse-object insertion order.
			expected.set_cell(bridge_cell.x, bridge_cell.y, WorldTypes.Layer.PATH, -1)
			WorldCommands.place_tile(expected, bridge_cell, WorldTypes.Tile.BRIDGE)
			WorldCommands.place_tile(expected, Vector2i(128, 128), WorldTypes.Tile.DIRT_ROAD)
			WorldCommands.place_tile(expected, sand_cell, WorldTypes.Tile.WET_SAND)
			check(session.world.snapshot() == expected.snapshot(), "complete islands, beaches, roads, bridges, vegetation, ruins and metadata synchronized")
			check(session.world.get_cell(bridge_cell.x, bridge_cell.y, 1) == WorldTypes.Tile.BRIDGE and session.world.is_walkable(bridge_cell), "bridge repair and deck navigation replicate to " + mode)
			check(not session.is_authority(), "client does not run authoritative simulation")
			print("CLIENT_EDIT_CONFIRMED")
	session.network.disconnect_game()
	check(session.world_origin_remote == (mode != "host"), "disconnected client snapshot remains excluded from local autosave")
	print("NETWORK_RESULT ", mode, ": ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

func _bridge_cell(world: WorldData) -> Vector2i:
	var first = Vector2i(-1, -1)
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			if local.z != WorldTypes.Layer.PATH or world.chunks[coords].objects[local] != WorldTypes.Tile.BRIDGE:
				continue
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if world.get_cell(pos.x, pos.y, 0) == WorldTypes.Tile.WATER and (first.x < 0 or pos < first):
				first = pos
	return first

func _sand_cell(world: WorldData) -> Vector2i:
	for y in range(world.map_size):
		for x in range(world.map_size):
			if world.get_cell(x, y, 0) == WorldTypes.Tile.SAND and world.is_clear(x, y):
				return Vector2i(x, y)
	return Vector2i(-1, -1)
