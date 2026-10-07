extends SceneTree

var failures = 0
var camera

func _initialize():
	call_deferred("_run")

func check(condition, message):
	if not condition:
		failures += 1
		push_error("CAMERA: " + message)

func send_key(key: int, pressed: bool, physical: int = 0):
	var event = InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key if physical == 0 else physical
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func center() -> Vector2:
	camera.force_update_scroll()
	return camera.get_screen_center_position()

func _run():
	camera = load("res://game_world/camera.tscn").instantiate()
	root.add_child(camera)
	root.get_node("Console").toggled.connect(func(open: bool): camera.input_enabled = not open)
	camera.set_process(false)
	camera.position_smoothing_enabled = false
	await process_frame
	check(center().is_equal_approx(Vector2(1024, 1024)), "initial view is centered on the world")
	var directions = {
		KEY_W: Vector2.UP, KEY_A: Vector2.LEFT,
		KEY_S: Vector2.DOWN, KEY_D: Vector2.RIGHT,
		KEY_UP: Vector2.UP, KEY_LEFT: Vector2.LEFT,
		KEY_DOWN: Vector2.DOWN, KEY_RIGHT: Vector2.RIGHT
	}
	for key in directions:
		await process_frame
		camera.position = Vector2.ZERO
		var before = center()
		send_key(key, true)
		camera._process(0.1)
		send_key(key, false)
		check((center() - before).is_equal_approx(directions[key] * 120), OS.get_keycode_string(key) + " moves the visible camera immediately")

	# A non-QWERTY logical key still uses the physical W position for movement.
	await process_frame
	camera.position = Vector2.ZERO
	var before = center()
	send_key(KEY_Z, true, KEY_W)
	camera._process(0.1)
	send_key(KEY_Z, false, KEY_W)
	check((center() - before).is_equal_approx(Vector2.UP * 120), "physical WASD is independent of keyboard layout")

	# Native key down/up can both arrive before the next rendered frame.
	await process_frame
	camera.position = Vector2.ZERO
	before = center()
	send_key(KEY_D, true)
	send_key(KEY_D, false)
	camera._process(1.0 / 60.0)
	check(center().x > before.x, "a brief native key tap is not lost between frames")
	await process_frame
	before = center()
	camera._process(1.0 / 60.0)
	check(center().is_equal_approx(before), "released key does not keep moving")

	var console = root.get_node("Console")
	console.toggle_console()
	before = center()
	send_key(KEY_D, true)
	camera._process(0.1)
	send_key(KEY_D, false)
	check(center().is_equal_approx(before), "typing in the console does not move the camera")
	console.toggle_console()
	await process_frame

	for target in [Vector2(-100000, -100000), Vector2(100000, 100000)]:
		camera.position = target
		camera._process(0.1)
		var half_view = root.get_visible_rect().size * 0.5 / camera.zoom
		var visible_center = center()
		check(visible_center.x >= half_view.x and visible_center.y >= half_view.y, "view stays inside top/left world bounds")
		check(visible_center.x <= 2048 - half_view.x and visible_center.y <= 2048 - half_view.y, "view stays inside bottom/right world bounds")
	camera.configure(16)
	camera._process(0.1)
	check(center().is_equal_approx(Vector2(64, 64)), "world smaller than viewport stays centered")

	# Exercise normal frame processing and smoothing, not only direct calls.
	camera.configure(256)
	camera.position_smoothing_enabled = true
	camera.reset_smoothing()
	camera.set_process(true)
	await process_frame
	before = center()
	send_key(KEY_D, true)
	await create_timer(0.15).timeout
	send_key(KEY_D, false)
	await create_timer(0.2).timeout
	check(center().x > before.x + 20, "held native input moves the smoothed view through normal frames")
	print("CAMERA_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
