extends SceneTree

var failures := 0
var closes := 0
var saves := 0
var fullscreens := 0
var game
var native_report := ""
var native_trace: NativeInputTrace

class NativeInputTrace extends Node:
	var camera: WorldCamera
	var events: Array[Dictionary] = []
	var zoom_frames: Array[float] = []
	func _input(event: InputEvent):
		if events.size() >= 512:
			return
		if event is InputEventPanGesture:
			events.append({"type": "scroll", "delta": [event.delta.x, event.delta.y]})
		elif event is InputEventMagnifyGesture:
			events.append({"type": "pinch", "factor": event.factor})
		elif event is InputEventMouseButton:
			events.append({"type": "button", "button": event.button_index, "pressed": event.pressed, "factor": event.factor, "position": [event.position.x, event.position.y]})
		elif event is InputEventMouseMotion:
			events.append({"type": "motion", "buttons": event.button_mask, "delta": [event.relative.x, event.relative.y], "position": [event.position.x, event.position.y]})
	func _process(_delta: float):
		if zoom_frames.size() < 512 and (zoom_frames.is_empty() or not is_equal_approx(zoom_frames.back(), camera.zoom.x)):
			zoom_frames.append(camera.zoom.x)

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("DESKTOP: " + message)

func key(code: Key, pressed: bool = true, modifiers: int = 0, echo: bool = false):
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	event.echo = echo
	event.meta_pressed = bool(modifiers & KEY_MASK_META)
	event.ctrl_pressed = bool(modifiers & KEY_MASK_CTRL)
	event.alt_pressed = bool(modifiers & KEY_MASK_ALT)
	event.shift_pressed = bool(modifiers & KEY_MASK_SHIFT)
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func click(pressed: bool = true, modifiers: int = 0):
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = root.get_final_transform() * (root.get_visible_rect().size * 0.5)
	event.global_position = event.position
	event.meta_pressed = bool(modifiers & KEY_MASK_META)
	event.ctrl_pressed = bool(modifiers & KEY_MASK_CTRL)
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func drag(relative: Vector2):
	var event := InputEventMouseMotion.new()
	var to_window := root.get_final_transform()
	event.position = to_window * (root.get_visible_rect().size * 0.5 + relative)
	event.global_position = event.position
	event.relative = to_window.basis_xform(relative)
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func primary_modifier() -> int:
	return KEY_MASK_META if OS.has_feature("macos") else KEY_MASK_CTRL

func make_game(path: String):
	root.get_node("Settings").saven_path = path
	root.get_node("Settings").save_before_quit = false
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	current_scene = game
	var world := WorldData.new(256, 17, game.session.content)
	WorldCommands.place_tile(world, Vector2i(128, 128), WorldTypes.Tile.LAND)
	check(game.session.replace_world(world, 23) == OK, "fixture world is configured")
	game.session.set_physics_process(false)
	game.camera.set_process(false)

func _run():
	var args := OS.get_cmdline_user_args()
	if args.size() >= 3 and args[0] == "--close-probe":
		_close_probe(args[1], args[2])
		return
	if args.size() >= 2 and args[0] == "--native":
		await _native_probe(args[1])
		return
	var path := "user://desktop-controls-" + str(OS.get_process_id())
	make_game(path)
	# Test close routing without ending this process; actual exit is tested below
	# in child processes using the production Main callback and private saves.
	game.desktop_shortcuts.close_requested.disconnect(game.request_close)
	game.desktop_shortcuts.close_requested.connect(func(): closes += 1)
	game.desktop_shortcuts.save_requested.connect(func(): saves += 1)
	game.desktop_shortcuts.fullscreen_requested.disconnect(game._toggle_fullscreen)
	game.desktop_shortcuts.fullscreen_requested.connect(func(): fullscreens += 1)
	await process_frame
	for code in [KEY_W, KEY_Q]:
		key(code, true, primary_modifier())
		key(code, true, primary_modifier(), true)
		key(code, false)
		game.camera._process(0.1)
	check(closes == 2, "primary+W/Q close exactly once; repeats are consumed")
	check(game.camera.position.is_zero_approx(), "close shortcuts do not move the camera")
	key(KEY_S, true, primary_modifier())
	key(KEY_S, false)
	await game.persistence.wait_idle()
	check(saves == 1 and FileAccess.file_exists(path.path_join(SaveService.FILE_NAME)), "primary+S reaches production saving")
	var saved := SaveService.load_game(path, game.session.content)
	check(saved.error == OK and saved.tick == 23, "keyboard save retains authoritative state")
	key(KEY_F, true, KEY_MASK_META | KEY_MASK_CTRL)
	key(KEY_F, false)
	key(KEY_F11)
	key(KEY_F11, false)
	check(fullscreens == 2, "Control+Command+F and F11 route fullscreen actions")
	key(KEY_W, true, primary_modifier() | KEY_MASK_SHIFT)
	key(KEY_W, false)
	check(closes == 2, "additional modifiers do not accidentally match window shortcuts")

	var console = root.get_node("Console")
	console.toggle_console()
	console.input_line.text = "wasd copy paste"
	key(KEY_A, true, primary_modifier())
	key(KEY_A, false)
	check(console.input_line.get_selected_text() == "wasd copy paste", "native select-all remains available in text fields")
	var before_text: String = console.input_line.text
	key(KEY_S, true, primary_modifier())
	key(KEY_S, false)
	key(KEY_W, true, primary_modifier())
	key(KEY_W, false)
	check(saves == 2 and closes == 3 and console.input_line.text == before_text, "save/close work with console focus without inserting text")
	await game.persistence.wait_idle()
	console.toggle_console()

	# Navigation gestures and Control-click (macOS secondary click) must not edit.
	game.map.is_pen_down = true
	game.map.pen_tile = WorldTypes.Tile.WATER
	var revision: int = game.session.world.revision
	click()
	drag(Vector2(40, 20))
	click(false)
	game.session.step()
	check(game.session.world.revision == revision and game.camera.position.is_equal_approx(Vector2(-20, -10)), "plain click-drag pans without painting an active editor tool")
	game.camera.restore_view(Vector2.ZERO, Vector2(2, 2))
	click(true, KEY_MASK_CTRL)
	click(false)
	game.session.step()
	check(game.session.world.revision == revision, "macOS Control-click never paints")
	click()
	click(false)
	game.session.step()
	check(game.session.world.revision > revision, "ordinary left-click still reaches the editor")
	game.map.is_pen_down = false
	var overlay := CanvasLayer.new()
	root.add_child(overlay)
	var button := Button.new()
	button.position = root.get_visible_rect().size * 0.5 - Vector2(50, 20)
	button.size = Vector2(100, 40)
	overlay.add_child(button)
	await process_frame
	click()
	drag(Vector2(40, 20))
	click(false)
	check(game.camera.position.is_zero_approx(), "dragging a UI control does not pan the world")
	overlay.queue_free()

	for mode in ["primary-w", "primary-q", "window", "remote", "inflight"]:
		var output: Array = []
		var child_path: String = path + "-" + mode
		var exit_code := OS.execute(OS.get_executable_path(), ["--path", ProjectSettings.globalize_path("res://"), "--headless", "--script", "res://tests/desktop_controls_test.gd", "--", "--close-probe", child_path, mode], output, true)
		var log_text := "\n".join(output)
		check(exit_code == 0 and "DESKTOP_CLOSE: PASS" in log_text and not "ERROR:" in log_text, "production close process " + mode + ": " + log_text)
		var result := SaveService.load_game(child_path, game.session.content)
		check(result.error == OK and result.world.world_seed == 17 and result.tick == (24 if mode == "inflight" else 23), "close autosave and retained remote-world policy: " + mode)
		ModFixture.remove_tree(child_path)
	ModFixture.remove_tree(path)
	print("DESKTOP_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _close_probe(path: String, mode: String):
	make_game(path)
	root.get_node("Settings").save_before_quit = true
	if mode == "remote":
		check(game.save_game() == OK, "local save before joining")
		check(game.session.replace_world(WorldData.new(256, 18, game.session.content), 0, true) == OK, "retained remote world")
	if mode == "inflight":
		game.save_game_async()
		game.session.tick = 24
		game.session.world.set_cell(127, 128, 0, WorldTypes.Tile.LAND)
	if mode == "window":
		game.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	else:
		key(KEY_Q if mode == "primary-q" else KEY_W, true, primary_modifier())
	check(game._closing and game.camera.position.is_zero_approx(), "actual close callback runs without camera movement")
	print("DESKTOP_CLOSE: ", "PASS" if failures == 0 else "FAIL", " ", mode)
	# Let the production close coroutine finish the active write, capture the
	# latest state, commit it and then terminate this process.
	if failures > 0:
		quit(1)

func _native_probe(path: String):
	make_game(path)
	root.title = "Endless Warfare - macOS controls check"
	root.get_node("Settings").save_before_quit = true
	check(await game.session.new_world(256, 12345) == OK, "native fixture generation")
	game.camera.set_process(true)
	native_trace = NativeInputTrace.new()
	native_trace.camera = game.camera
	native_trace.process_priority = 100
	game.add_child(native_trace)
	native_report = path.path_join("controls.json")
	DirAccess.make_dir_recursive_absolute(path)
	game.game_saved.connect(_write_native_report)
	game.desktop_shortcuts.fullscreen_requested.connect(func(): call_deferred("_write_native_report"))
	_write_native_report()
	print("DESKTOP_NATIVE_READY: ", native_report)
	await create_timer(240.0).timeout
	# A timeout is a failed unattended native check, never a silent pass.
	push_error("DESKTOP_NATIVE: timed out")
	quit(1)

func _write_native_report():
	var report := {
		"position": [game.camera.position.x, game.camera.position.y],
		"zoom": game.camera.zoom.x,
		"target_zoom": game.camera.target_zoom.x,
		"window_mode": root.mode,
		"window_size": [root.size.x, root.size.y],
		"viewport_size": [root.get_visible_rect().size.x, root.get_visible_rect().size.y],
		"stretch": [root.get_final_transform().x.x, root.get_final_transform().y.y],
		"screen_scale": DisplayServer.screen_get_scale(root.current_screen),
		"closing": game._closing,
		"input_events": native_trace.events,
		"zoom_frames": native_trace.zoom_frames,
	}
	var file := FileAccess.open(native_report, FileAccess.WRITE)
	file.store_string(JSON.stringify(report))
	print("DESKTOP_NATIVE_STATE: ", JSON.stringify(report))
