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
func write_json(path: String, value: Dictionary) -> void:
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(value))
	file.close()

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

	# Build and mount a real Godot 4 PCK, rather than only mocking its header.
	var folder = "user://mod-test-" + str(OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var scene_path = folder.path_join("entry.tscn")
	var scene = FileAccess.open(scene_path, FileAccess.WRITE)
	scene.store_string('[gd_scene format=3]\n\n[node name="Fixture" type="Node"]\n')
	scene.close()
	var packer = PCKPacker.new()
	check(packer.pck_start(folder.path_join("fixture.pck")) == OK, "create test content pack")
	check(packer.add_file("res://mod_content/TestFixture/main.tscn", scene_path) == OK, "pack namespaced entry scene")
	check(packer.flush() == OK, "write test content pack")
	var manifest = {"schema_version": 1, "id": "TestFixture", "version": "1.0.0", "game_versions": ["0.3.*"], "enabled": false, "pack": "fixture.pck", "entry_scene": "res://mod_content/TestFixture/main.tscn"}
	var info = folder.path_join("info.json")
	var manager = ModManager.new()
	var parent = Node.new()
	root.add_child(parent)
	root.add_child(manager)
	write_json(info, manifest)
	check(manager.import_pack(info) == OK and manager.packs.is_empty() and not ResourceLoader.exists(manifest.entry_scene), "disabled pack is not mounted or registered")
	manifest.enabled = true
	var legacy = FileAccess.open(folder.path_join("legacy.pck"), FileAccess.WRITE)
	for number in [0x43504447, 1, 3, 5, 0]:
		legacy.store_32(number)
	legacy.close()
	manifest.pack = "legacy.pck"
	write_json(info, manifest)
	check(manager.import_pack(info) == ERR_FILE_UNRECOGNIZED, "Godot 3 binary pack rejected before mounting")
	manifest.pack = "fixture.pck"
	manifest.game_versions = ["0.1.*"]
	write_json(info, manifest)
	check(manager.import_pack(info) == ERR_UNAVAILABLE, "incompatible game version rejected")
	manifest.game_versions = ["0.3.*"]
	write_json(info, manifest)
	check(manager.import_pack(info) == OK, "real Godot 4 pack loads")
	check(manager.import_pack(info) == ERR_ALREADY_EXISTS, "duplicate mod rejected")
	manager.activate_packs(parent)
	manager.activate_packs(parent)
	check(parent.get_child_count() == 1 and parent.get_child(0).name == "TestFixture", "mod activates only once")
	check(manager.clear_loaded_packs() == 1, "deactivate registered mod")
	await process_frame
	check(parent.get_child_count() == 0, "deactivation frees entry scene")
	manifest.pack = "../fixture.pck"
	check(not ModManager.valid_manifest(manifest), "manifest pack must be local filename")
	manager.queue_free()
	parent.queue_free()
	for name in ["entry.tscn", "fixture.pck", "legacy.pck", "info.json"]:
		DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder)
	print("SERVICES_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
