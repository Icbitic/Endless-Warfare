extends SceneTree

var failures: int = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("PACKED_MODS: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var roots: Array[String] = [OS.get_cmdline_user_args()[0]]
	var result = ModLoader.new().build(roots, "0.3.0")
	check(result.error == OK, "raw mod files load from exported pack")
	if result.error != OK:
		quit(1)
		return
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	current_scene = game
	var session: GameSession = game.session
	session.set_physics_process(false)
	check(session.configure_mods(result.configuration) == OK, "exported SDK accepts mod configuration")
	check(session.content.resolve("orchard:fern") >= 14 and session.content.resolve("beacon:lamp") >= 14, "both mod tiers available in export")
	check(await session.new_world(32, 42) == OK, "packed world generation")
	WorldCommands.place_tile(session.world, Vector2i(16, 16), 0)
	WorldCommands.place_tile(session.world, Vector2i(16, 16), session.content.resolve("beacon:lamp"))
	for _i in range(5):
		session.step()
	var record = session.world.mod_state.get_value("things", "16:16:5", {})
	check(record.get("state", {}).get("charge") == 1, "raw mod script ticks against exported core bytecode")
	var decoded = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(session.world))), session.content)
	check(decoded.error == OK, "packed mod save round trip")
	check(not DirAccess.dir_exists_absolute("res://tests"), "tests excluded")
	check(not DirAccess.dir_exists_absolute("res://legacy"), "legacy excluded")
	check(not DirAccess.dir_exists_absolute("res://examples"), "SDK examples excluded")
	check(not FileAccess.file_exists("res://asset/originals/before-dynamic-shadows/manifest.json"), "original art backups excluded")
	print("PACKED_MODS_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
