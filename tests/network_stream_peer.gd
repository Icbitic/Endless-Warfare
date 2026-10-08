extends SceneTree

var failures = 0
var session: GameSession

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("NETWORK_STREAM: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 120
	var args = OS.get_cmdline_user_args()
	var mode = args[0]
	var main = Node.new()
	main.name = "Main"
	root.add_child(main)
	session = GameSession.new()
	session.name = "Session"
	main.add_child(session)
	session.terrain_stream.prefetch_regions = 0
	var profile = TerrainGenerationProfile.new()
	var plan = OceanLayoutPlan.create(4096, 42, profile)
	var remote: Vector2i = plan.island_groups[-1].center
	if ProceduralTerrain.region_at(remote) == ProceduralTerrain.region_at(plan.start):
		remote = plan.island_groups[0].center
	var coords = ProceduralTerrain.region_at(remote)
	if mode == "host":
		check(await session.new_world(4096, 42) == OK, "host creates a streamed ocean")
		check(not session.world.is_area_loaded(Rect2i(remote, Vector2i.ONE)), "remote edit targets terrain initially unloaded on the host")
		check(session.network.host(int(args[1])) == OK, "host starts")
		print("HOST_READY")
		for _attempt in range(600):
			await create_timer(0.05).timeout
			if session.world.get_cell(remote.x, remote.y, 2) == WorldTypes.Tile.CLEAN_FLOOR:
				break
		check(session.world.is_area_loaded(Rect2i(remote, Vector2i.ONE)) and session.world.get_cell(remote.x, remote.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "server loads remote terrain before applying the authoritative edit")
		check(session.world.edit_snapshot() == [[remote.x, remote.y, 2, WorldTypes.Tile.CLEAN_FLOOR]], "host journals only the changed layer")
		await create_timer(12.0).timeout
	else:
		check(session.network.join_game("127.0.0.1", int(args[1])) == OK, "client connects")
		for _attempt in range(600):
			await create_timer(0.05).timeout
			if session.network.ready_for_commands:
				break
		check(session.network.ready_for_commands and session.world != null, "procedural snapshot arrives")
		if session.world:
			check(session.world.is_procedural() and session.world.chunks.is_empty(), "join transfers descriptor and journal without the host's resident baseline chunks")
			if mode == "late":
				check(session.world.get_cell(remote.x, remote.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "late join preserves the edit before local terrain generation")
			session.terrain_stream.request_view(Rect2i(remote, Vector2i.ONE))
			for _attempt in range(2400):
				await process_frame
				if session.world.is_area_loaded(Rect2i(remote - Vector2i.ONE * 16, Vector2i.ONE * 33)):
					break
			check(session.world.is_walkable(remote), "client independently generates the same useful island interior")
			if mode == "client":
				check(session.request_command({"type": "place_tile", "position": [remote.x, remote.y], "tile": WorldTypes.Tile.CLEAN_FLOOR}) == OK, "remote island edit submitted")
				for _attempt in range(600):
					await create_timer(0.05).timeout
					if session.world.get_cell(remote.x, remote.y, 2) == WorldTypes.Tile.CLEAN_FLOOR:
						break
			check(session.world.edit_snapshot() == [[remote.x, remote.y, 2, WorldTypes.Tile.CLEAN_FLOOR]], "authoritative journal agrees on " + mode)
			var expected = ProceduralTerrain.generate_region(coords, 4096, 42, profile, session.content)
			var baseline = WorldData.new(4096, 42, session.content)
			baseline.chunks.assign(expected.chunks)
			baseline.set_cell(remote.x, remote.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
			var same = true
			for y in range(remote.y - 16, remote.y + 17):
				for x in range(remote.x - 16, remote.x + 17):
					if ProceduralTerrain.region_at(Vector2i(x, y)) != coords:
						continue
					for layer in range(6):
						same = same and baseline.get_cell(x, y, layer) == session.world.get_cell(x, y, layer)
			check(same, "generated baseline and authoritative edit agree on all six layers")
	session.network.disconnect_game()
	print("NETWORK_STREAM_RESULT ", mode, ": ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
