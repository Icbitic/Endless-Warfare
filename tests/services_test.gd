extends SceneTree

var failures: int = 0
var captured: Array = []
func _initialize() -> void:
	call_deferred("_run")
func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SERVICES: " + message)
func record(text: String, amount: int, enabled: bool) -> void:
	captured.append([text, amount, enabled])
func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var registry = CommandRegistry.new()
	registry.register_command("record", record, "Capture typed arguments.", [["text", TYPE_STRING], ["amount", TYPE_INT, 4], ["enabled", TYPE_BOOL, false]])
	var results = registry.execute_line('record "hello; world" 12 true; record ""; record "escaped \\"quote\\"" 5 false'.replace('\\\\', '\\'))
	check(results.size() == 3 and captured == [["hello; world", 12, true], ["", 4, false], ['escaped "quote"', 5, false]], "quoted semicolons, escaped quotes, empty strings and defaults")
	for bad in ['record "unterminated', 'record hi broken', 'record hi 2 maybe', 'record hi 2 true extra', 'absent']:
		check(registry.execute_line(bad)[0].error != OK, "reject invalid command: " + bad)
	check(captured.size() == 3, "invalid commands never call game code")
	check(registry.autocomplete("rec") == "record", "command completion")
	registry.unregister_command("record")
	check(registry.execute_line("record hi")[0].error != OK, "unregistered command unavailable")
	var console = root.get_node("Console")
	for i in range(130):
		console.execute("echo line" + str(i))
	for i in range(600):
		console.write_line("bounded line " + str(i))
	check(console.history.size() == 100 and console.history[0] == "echo line30", "history retains newest bounded entries")
	check(console.output.get_paragraph_count() <= 500, "output memory stays bounded")
	for pressed in [true, false]:
		var key = InputEventKey.new()
		key.keycode = KEY_QUOTELEFT
		key.ctrl_pressed = true
		key.pressed = pressed
		Input.parse_input_event(key)
	Input.flush_buffered_events()
	await process_frame
	check(console.is_focus and console.input_line.has_focus(), "press/release toggles console exactly once and focuses input")
	console.toggle_console()
	check(not console.input_line.has_focus(), "closed console releases keyboard focus")

	# Exercise the same schema-2 startup path as Main. Failed discovery leaves
	# the session untouched and can be retried before configuration is committed.
	var folder = "user://services-mods-" + str(OS.get_process_id())
	ModFixture.install(folder, false)
	var info = folder.path_join("orchard/info.json")
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(info))
	manifest.enabled = false
	ModFixture.write_json(info, manifest)
	var disabled = ModLoader.new().build([folder], "0.3.0")
	check(disabled.error == OK and disabled.configuration.content.profile().is_empty(), "disabled content mod is not registered")
	var manager = ModManager.new()
	var session = GameSession.new()
	root.add_child(session)
	session.set_physics_process(false)
	root.add_child(manager)
	var original: String = session.content.fingerprint()
	manifest.enabled = true
	manifest.game_versions = ["0.1.*"]
	ModFixture.write_json(info, manifest)
	check(manager.configure_session(session, [folder], "0.3.0") == ERR_UNAVAILABLE and not manager.last_error.is_empty(), "incompatible mod version rejected by startup")
	check(manager.configuration == null and session.content.fingerprint() == original, "failed startup preserves the session registry")
	var old_manifest = {"schema_version": 1, "id": "TestFixture", "version": "1.0.0", "game_versions": ["0.3.*"], "enabled": true, "pack": "fixture.pck", "entry_scene": "res://mod_content/TestFixture/main.tscn"}
	ModFixture.write_json(info, old_manifest)
	check(manager.configure_session(session, [folder], "0.3.0") == ERR_INVALID_DATA and not ResourceLoader.exists(old_manifest.entry_scene), "retired scene packs are rejected without mounting resources")
	manifest.game_versions = ["0.3.*"]
	ModFixture.write_json(info, manifest)
	check(manager.configure_session(session, [folder, folder], "0.3.0") == ERR_ALREADY_EXISTS, "duplicate mod IDs rejected before configuration")
	check(manager.configure_session(session, [folder], "0.3.0") == OK and manager.last_error.is_empty(), "valid startup succeeds after failed attempts")
	check(session.content.resolve("orchard:fern") >= TileCatalog.DEFINITIONS.size() and "orchard 1.0.0 (content)" in manager.list_mods(), "startup and console listing share one mod configuration")
	check(manager.configure_session(session, [folder], "0.3.0") == ERR_BUSY, "active configuration cannot be replaced or activated twice")
	manager.queue_free()
	session.queue_free()
	ModFixture.remove_tree(folder)
	print("SERVICES_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
