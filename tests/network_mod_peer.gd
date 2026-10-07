extends SceneTree

var failures: int = 0
var directory = "user://network-mod-test-" + str(OS.get_process_id())

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("NETWORK_MODS: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var arguments = OS.get_cmdline_user_args()
	var mode = arguments[0]
	var port = int(arguments[1])
	ModFixture.install(directory, mode != "mismatch")
	var loaded = ModLoader.new().build([directory], "0.3.0")
	check(loaded.error == OK, "fixture mods load")
	if loaded.error != OK:
		quit(1)
		return
	var main = Node.new()
	main.name = "Main"
	root.add_child(main)
	var session = GameSession.new()
	session.name = "Session"
	main.add_child(session)
	check(session.configure_mods(loaded.configuration) == OK, "configure matching profile")
	var key = ModStateStore.thing_key(Vector2i(64, 64), 5)
	if mode == "host":
		await session.new_world(128, 8989)
		session.paused = true
		WorldCommands.place_tile(session.world, Vector2i(64, 64), session.content.resolve("orchard:grassland"))
		WorldCommands.place_tile(session.world, Vector2i(65, 64), 0)
		WorldCommands.place_tile(session.world, Vector2i(64, 64), session.content.resolve("beacon:lamp"))
		session.mod_runtime.synchronize()
		var context = ModContext.new(session, "beacon")
		context.set_thing_state({"position": Vector2i(64, 64), "layer": 5, "definition": "beacon:lamp"}, {"charge": 7})
		context.set_state("seconds_active", 42)
		for index in range(80):
			context.set_state("sample_" + str(index), {"value": index})
		check(session.network.host(port) == OK, "host binds")
		print("HOST_READY")
		for _i in range(300):
			await create_timer(0.05).timeout
			if session.world.mod_state.get_value("things", key).state.charge == 0 and session.world.get_cell(65, 64, 5) == session.content.resolve("orchard:fern"):
				break
		check(session.world.mod_state.get_value("things", key).state.charge == 0, "peer's code-mod command executed on host")
		check(session.world.get_cell(65, 64, 5) == session.content.resolve("orchard:fern"), "peer can place mod content")
		await create_timer(5.0).timeout
	elif mode == "mismatch":
		await session.new_world(32, 17)
		var original = session.world
		check(session.network.join_game("127.0.0.1", port) == OK, "mismatched peer connects transport")
		for _i in range(100):
			await create_timer(0.05).timeout
			if not session.network.last_rejection.is_empty():
				break
		check(session.network.last_rejection.begins_with("Mod mismatch"), "mismatch receives readable rejection")
		check(not session.network.ready_for_commands and session.world == original and session.world.world_seed == 17, "rejection occurs before replacing local world")
	else:
		check(session.network.join_game("127.0.0.1", port) == OK, "matching peer connects")
		for _i in range(200):
			await create_timer(0.05).timeout
			if session.network.ready_for_commands:
				break
		check(session.network.ready_for_commands, "matching profile snapshot finishes")
		if session.world:
			check(session.world.get_cell(64, 64, 0) == session.content.resolve("orchard:grassland"), "new terrain ID synchronized")
			check(session.world.get_cell(64, 64, 5) == session.content.resolve("beacon:lamp"), "scripted thing definition synchronized")
			check(session.world.mod_state.get_value("systems", "beacon:seconds_active") == 42, "system state synchronized")
			check(session.world.mod_state.get_value("systems", "beacon:sample_79").value == 79, "snapshot streams more than one batch of mod state")
			check(session.world.mod_state.get_value("things", key).state.charge == (7 if mode == "client" else 0), "initial and late-join behavior state synchronized")
			if mode == "client":
				session.request_command({"type": "beacon:reset", "payload": {"position": [64, 64]}})
				session.request_command({"type": "place_tile", "position": [65, 64], "tile": session.content.resolve("orchard:fern")})
				for _i in range(40):
					await create_timer(0.05).timeout
					if session.world.mod_state.get_value("things", key).state.charge == 0 and session.world.get_cell(65, 64, 5) == session.content.resolve("orchard:fern"):
						break
			check(session.world.mod_state.get_value("things", key).state.charge == 0, "host's behavior state delta received")
			check(session.world.get_cell(65, 64, 5) == session.content.resolve("orchard:fern"), "host's mod content edit received")
			var tick = session.tick
			session.step()
			check(session.tick == tick and not session.is_authority(), "client does not tick mod systems")
	session.network.disconnect_game()
	if mode == "client" or mode == "late":
		session.paused = false
		session.tick = 19
		session.step()
		check(session.world.mod_state.get_value("systems", "beacon:seconds_active") == 43, "retained world initializes authoritative mod systems after disconnect")
	main.queue_free()
	await process_frame
	ModFixture.remove_tree(directory)
	print("NETWORK_MODS_RESULT ", mode, ": ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
