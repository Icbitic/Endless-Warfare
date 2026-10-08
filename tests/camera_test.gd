extends SceneTree

var failures := 0
var camera: WorldCamera
var clicked_points: Array[Vector2] = []

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("CAMERA: " + message)

func dispatch(event: InputEvent):
	if event is InputEventGesture:
		# Deliver gestures in viewport coordinates through the GUI/input pipeline.
		root.push_input(event, true)
		return
	if event is InputEventMouse:
		# Input.parse_input_event expects window coordinates, including stretch.
		var to_window := root.get_final_transform()
		event.position = to_window * event.position
		event.global_position = event.position
		if event is InputEventMouseMotion:
			event.relative = to_window.basis_xform(event.relative)
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func send_key(key: int, pressed: bool, physical: int = 0, modifiers: int = 0, echo: bool = false):
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key if physical == 0 else physical
	event.pressed = pressed
	event.meta_pressed = bool(modifiers & KEY_MASK_META)
	event.ctrl_pressed = bool(modifiers & KEY_MASK_CTRL)
	event.alt_pressed = bool(modifiers & KEY_MASK_ALT)
	event.shift_pressed = bool(modifiers & KEY_MASK_SHIFT)
	event.echo = echo
	dispatch(event)

func wheel(button: MouseButton, point: Vector2, factor: float = 1.0, pressed: bool = true, shift: bool = false, canceled: bool = false):
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = point
	event.global_position = point
	event.factor = factor
	event.pressed = pressed
	event.shift_pressed = shift
	event.canceled = canceled
	dispatch(event)

func gesture(delta: Vector2, point: Vector2, shift: bool = false):
	var event := InputEventPanGesture.new()
	# Cocoa scroll points remain unchanged by the viewport's stretch transform.
	event.delta = delta
	event.position = point
	event.shift_pressed = shift
	dispatch(event)

func pinch(factor: float, point: Vector2):
	var event := InputEventMagnifyGesture.new()
	event.factor = factor
	event.position = point
	dispatch(event)

func motion(relative: Vector2, point: Vector2, buttons: int = MOUSE_BUTTON_MASK_LEFT):
	var event := InputEventMouseMotion.new()
	event.relative = relative
	event.position = point
	event.button_mask = buttons
	dispatch(event)

func reset_view(level: float = 2.0):
	camera.restore_view(Vector2.ZERO, Vector2.ONE * level)

func center() -> Vector2:
	camera.force_update_scroll()
	return camera.get_screen_center_position()

func world_at(point: Vector2) -> Vector2:
	camera.force_update_scroll()
	return root.get_canvas_transform().affine_inverse() * point

func settle(frames: int = 60):
	for _frame in range(frames):
		camera._process(1.0 / 60.0)

func settle_window() -> void:
	# Cocoa focus/resize callbacks can arrive after the requested viewport size.
	# Let those callbacks settle before injecting a synthetic drag or gesture.
	var native = DisplayServer.get_name() != "headless"
	if native:
		root.grab_focus()
	var previous = root.get_final_transform()
	var stable = 0
	for _frame in range(120):
		await process_frame
		var current = root.get_final_transform()
		if current == previous and (not native or root.has_focus() and camera._window_focused):
			stable += 1
			if stable >= 3:
				return
		else:
			stable = 0
		previous = current
	check(false, "native test window acquires focus and settles its stretch transform")

func check_drag_sampling():
	var tracker := DragMomentum.new()
	var velocity := Vector2(1200, -300)
	for frequency in [30, 60, 125, 1000]:
		tracker.begin(0)
		var previous := 0
		for step in range(1, frequency + 1):
			var now := roundi(step * 1000000.0 / frequency)
			tracker.sample(velocity * ((now - previous) / 1000000.0), now)
			previous = now
		check(tracker.release_velocity(1000000, 40, 2400).distance_to(velocity) < 0.1,
			"drag speed is consistent with " + str(frequency) + " samples per second")
		check(tracker._times.size() <= DragMomentum.MAX_SAMPLES, "high-rate pointer history stays bounded")
	tracker.begin(0)
	tracker.sample(Vector2(96, 0), 80000)
	check(tracker.release_velocity(120000, 40, 2400).is_equal_approx(Vector2(600, 0)), "pausing before release reduces the glide")
	check(tracker.release_velocity(200000, 40, 2400).is_zero_approx(), "holding the map still removes old momentum")
	tracker.begin(0)
	tracker.sample(Vector2(200, 0), 80000)
	tracker.sample(Vector2(-96, 0), 160000)
	check(tracker.release_velocity(160000, 40, 2400).is_equal_approx(Vector2(-1200, 0)), "recent reversal replaces earlier drag direction")
	tracker.begin(0)
	tracker.sample(Vector2(2, 0), 80000)
	check(tracker.release_velocity(80000, 40, 2400).is_zero_approx(), "precise slow drags do not cause a creeping glide")
	tracker.begin(0)
	tracker.sample(Vector2(800, 600), 80000)
	var limited := tracker.release_velocity(80000, 40, 2400)
	check(is_equal_approx(limited.length(), 2400.0) and limited.normalized().is_equal_approx(Vector2(0.8, 0.6)), "fast flings are capped without changing direction")
	tracker.begin(0)
	tracker.sample(Vector2(30, 0), 0)
	check(tracker.release_velocity(0, 40, 2400).is_zero_approx(), "same-timestamp events cannot create an infinite fling")
	tracker.begin(0)
	tracker.sample(Vector2(96, 0), 80000)
	tracker.sample(Vector2(NAN, 0), 81000)
	tracker.sample(Vector2(100000, 0), 40000)
	check(tracker.release_velocity(80000, 40, 2400).is_equal_approx(Vector2(1200, 0)), "invalid or out-of-order motion cannot corrupt momentum")

func start_glide(velocity: Vector2 = Vector2(1200, 0), level: float = 2.0):
	reset_view(level)
	wheel(MOUSE_BUTTON_MIDDLE, root.get_visible_rect().size * 0.5)
	# Recorded timestamps keep frame-rate comparisons independent of OS input
	# batching. Timed events below also exercise the complete release pipeline.
	var now := Time.get_ticks_usec()
	camera._drag_momentum.begin(now - 80000)
	camera._drag_momentum.sample(velocity * 0.04, now - 40000)
	camera._drag_momentum.sample(velocity * 0.04, now)
	camera._release_drag(false, now)
	wheel(MOUSE_BUTTON_MIDDLE, root.get_visible_rect().size * 0.5, 1.0, false)

func check_drag_inertia(point: Vector2):
	check_drag_sampling()
	var velocity := Vector2(1000, -300)
	var destinations: Array[Vector2] = []
	for fps in [30, 60, 144]:
		start_glide(velocity)
		var previous_speed := camera._inertia_velocity.length()
		for _frame in range(fps):
			var before := camera.position
			camera._process(1.0 / fps)
			check((camera.position - before).dot(velocity) >= 0.0 and camera._inertia_velocity.length() <= previous_speed + 0.01,
				"released drag slows monotonically without reversing or oscillating")
			previous_speed = camera._inertia_velocity.length()
		var expected := velocity.normalized() * ((velocity.length() - WorldCamera.DRAG_STOP_SPEED) / camera.drag_inertia_friction) / 2.0
		check(camera.position.distance_to(expected) < 0.02 and camera._inertia_velocity.is_zero_approx(), "glide reaches its bounded stop at " + str(fps) + " FPS")
		destinations.append(camera.position)
	check(destinations[0].distance_to(destinations[2]) < 0.02, "drag inertia travel is independent of frame rate")
	for level in [1.0, 2.35, 6.0]:
		start_glide(velocity, level)
		settle()
		check((camera.position * level).distance_to(destinations[0] * 2.0) < 0.02, "glide travels the same screen distance at every zoom")

	start_glide()
	wheel(MOUSE_BUTTON_MIDDLE, point)
	var stopped := camera.position
	camera._process(0.1)
	check(camera.position == stopped and camera._inertia_velocity.is_zero_approx(), "grabbing the map immediately stops an existing glide")
	wheel(MOUSE_BUTTON_MIDDLE, point, 1.0, false)
	start_glide()
	send_key(KEY_A, true)
	camera._process(0.1)
	send_key(KEY_A, false)
	check(camera.position.x < 0.0 and camera._inertia_velocity.is_zero_approx(), "keyboard movement takes over without fighting the glide")
	start_glide()
	var anchor := world_at(point)
	wheel(MOUSE_BUTTON_WHEEL_UP, point)
	settle()
	check(camera._inertia_velocity.is_zero_approx() and world_at(point).distance_to(anchor) < 0.02, "zoom cancels inertia and preserves the pointer anchor")
	start_glide()
	camera._on_focus_exited()
	camera._on_focus_entered()
	camera._process(0.1)
	check(camera.position.is_zero_approx(), "focus changes discard inertia instead of reviving it")
	start_glide()
	camera.input_enabled = false
	camera._process(0.1)
	camera.input_enabled = true
	check(camera.position.is_zero_approx(), "opening the console or disabling controls stops inertia")
	start_glide()
	root.mouse_exited.emit()
	camera._process(0.1)
	check(camera.position.is_zero_approx(), "leaving the window stops inertia")
	start_glide()
	camera.restore_view(Vector2(50, 20), Vector2(2, 2))
	camera._process(0.1)
	check(camera.position == Vector2(50, 20), "restoring a saved view discards old momentum")
	start_glide()
	camera.center_on_world()
	camera._process(0.1)
	check(camera.position.is_zero_approx(), "centering the map discards old momentum")
	start_glide()
	var field := LineEdit.new()
	root.add_child(field)
	field.grab_focus()
	camera._process(0.1)
	check(camera.position.is_zero_approx(), "focused UI stops a glide before moving the camera")
	field.release_focus()
	field.queue_free()
	await process_frame

	start_glide(Vector2(1200, 600))
	var limit := 1024.0 - root.get_visible_rect().size.x * 0.5 / camera.zoom.x
	camera.position.x = limit - 1.0
	camera._process(0.1)
	check(is_equal_approx(camera.position.x, limit) and camera._inertia_velocity.x == 0.0 and camera._inertia_velocity.y > 0.0,
		"map edges stop the blocked momentum axis and retain motion along the edge")
	stopped = camera.position
	camera._process(0.1)
	check(camera.position.x == stopped.x and camera.position.y > stopped.y, "gliding along a boundary does not bounce or accumulate blocked velocity")

	# Timed input covers mouse and click-drag trackpad releases, including
	# devices whose motion events omit relative deltas and button masks.
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		reset_view()
		var clicks_before := clicked_points.size()
		wheel(button, point)
		for step in range(1, 7):
			await create_timer(0.016).timeout
			motion(Vector2.ZERO, point + Vector2(16, -8) * step, 0)
			camera._process(1.0 / 60.0)
			check(camera.position.is_equal_approx(Vector2(-8, 4) * step), "held drag follows the pointer without added smoothing or inertia")
		wheel(button, point + Vector2(96, -48), 1.0, false)
		var release_speed := camera._inertia_velocity.length()
		stopped = camera.position
		camera._process(1.0 / 60.0)
		check(camera.position.x < stopped.x and camera.position.y > stopped.y and release_speed > 100.0 and camera._inertia_velocity.length() < release_speed,
			"mouse/trackpad release starts a smooth glide in the dragged direction")
		check(clicked_points.size() == clicks_before, "an inertial drag never emits a painting click")
		settle()
		check(camera._inertia_velocity.is_zero_approx(), "real input glide settles promptly")

	reset_view()
	wheel(MOUSE_BUTTON_LEFT, point)
	await create_timer(0.016).timeout
	motion(Vector2.ZERO, point + Vector2(48, 0), 0)
	await create_timer(0.12).timeout
	wheel(MOUSE_BUTTON_LEFT, point + Vector2(48, 0), 1.0, false)
	stopped = camera.position
	camera._process(0.1)
	check(camera.position == stopped and camera._inertia_velocity.is_zero_approx(), "drag then hold still releases without an unwanted fling")
	reset_view()
	wheel(MOUSE_BUTTON_MIDDLE, point)
	await create_timer(0.016).timeout
	motion(Vector2.ZERO, point + Vector2(48, 0), 0)
	wheel(MOUSE_BUTTON_MIDDLE, point + Vector2(48, 0), 1.0, false, false, true)
	stopped = camera.position
	camera._process(0.1)
	check(camera.position == stopped and camera._inertia_velocity.is_zero_approx(), "canceled releases discard sampled momentum")
	reset_view()

func _run():
	camera = load("res://game_world/camera.tscn").instantiate()
	root.add_child(camera)
	camera.world_clicked.connect(func(position: Vector2): clicked_points.append(position))
	root.get_node("Console").toggled.connect(func(open: bool): camera.input_enabled = not open)
	camera.set_process(false)
	await settle_window()
	check(center().is_equal_approx(Vector2(1024, 1024)), "initial view is centered on the world")
	var directions := {
		KEY_W: Vector2.UP, KEY_A: Vector2.LEFT, KEY_S: Vector2.DOWN, KEY_D: Vector2.RIGHT,
		KEY_UP: Vector2.UP, KEY_LEFT: Vector2.LEFT, KEY_DOWN: Vector2.DOWN, KEY_RIGHT: Vector2.RIGHT
	}
	for key in directions:
		reset_view()
		var before := center()
		send_key(key, true)
		camera._process(0.1)
		send_key(key, false)
		var movement := center() - before
		check(movement.normalized().is_equal_approx(directions[key]) and movement.length() > 20.0 and movement.length() < 45.0,
			OS.get_keycode_string(key) + " responds promptly with eased acceleration")

	reset_view()
	send_key(KEY_Z, true, KEY_W)
	camera._process(0.1)
	send_key(KEY_Z, false, KEY_W)
	check(camera.position.y < -20.0 and is_zero_approx(camera.position.x), "physical WASD works with non-QWERTY layouts")

	reset_view()
	send_key(KEY_D, true)
	send_key(KEY_D, false)
	camera._process(1.0 / 60.0)
	check(camera.position.x > 0.1, "a complete key tap between rendered frames is preserved")
	settle()
	var stopped := camera.position
	settle(10)
	check(camera.position.is_equal_approx(stopped) and stopped.x < 15.0, "a released tap settles promptly with bounded travel")

	# Integration should give the same travel and braking at different frame rates.
	var travel: Array[float] = []
	for fps in [30, 60, 144]:
		reset_view()
		send_key(KEY_D, true)
		for _frame in range(fps):
			camera._process(1.0 / fps)
		send_key(KEY_D, false)
		for _frame in range(fps / 2):
			camera._process(1.0 / fps)
		travel.append(camera.position.x)
	check(travel.max() - travel.min() < 0.1, "movement and braking are consistent at 30/60/144 FPS")
	var screen_travel: Array[float] = []
	for level in [1.0, 2.0, 4.0]:
		reset_view(level)
		send_key(KEY_D, true)
		camera._process(0.1)
		send_key(KEY_D, false)
		screen_travel.append(camera.position.x * level)
	check(screen_travel.max() - screen_travel.min() < 0.1, "keyboard speed stays consistent on screen across zoom levels")
	reset_view()
	send_key(KEY_D, true, 0, KEY_MASK_SHIFT)
	camera._process(0.1)
	send_key(KEY_D, false)
	check(camera.position.x > 50.0, "Shift provides faster panning")
	reset_view()
	send_key(KEY_D, true)
	send_key(KEY_W, true)
	camera._process(0.1)
	send_key(KEY_D, false)
	send_key(KEY_W, false)
	check(camera.position.length() < 45.0 and camera.position.x > 0.0 and camera.position.y < 0.0, "diagonal speed is normalized")

	for modifier in [KEY_MASK_META, KEY_MASK_CTRL, KEY_MASK_ALT]:
		for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_UP, KEY_PLUS]:
			reset_view()
			send_key(key, true, 0, modifier)
			camera._process(0.1)
			send_key(key, false)
			check(camera.position.is_zero_approx() and camera.zoom == Vector2(2, 2), "modified " + OS.get_keycode_string(key) + " never becomes camera input")
	reset_view()
	send_key(KEY_D, true)
	camera._process(0.1)
	send_key(KEY_META, true)
	stopped = camera.position
	camera._process(0.1)
	send_key(KEY_META, false)
	send_key(KEY_D, true, 0, 0, true)
	camera._process(0.1)
	send_key(KEY_D, false)
	check(camera.position.is_equal_approx(stopped), "Command cancels existing movement; a repeat cannot revive it")

	var console = root.get_node("Console")
	console.toggle_console()
	stopped = camera.position
	send_key(KEY_D, true)
	camera._process(0.1)
	send_key(KEY_D, false)
	check(camera.position.is_equal_approx(stopped), "console typing never moves the camera")
	console.toggle_console()
	var field := LineEdit.new()
	field.position = Vector2(10, 10)
	field.size = Vector2(200, 40)
	root.add_child(field)
	field.grab_focus()
	send_key(KEY_W, true)
	camera._process(0.1)
	send_key(KEY_W, false)
	check(camera.position.is_equal_approx(stopped), "all focused UI fields suppress world controls")
	field.release_focus()
	field.queue_free()
	await process_frame

	var point := root.get_visible_rect().size * Vector2(0.68, 0.62)
	reset_view()
	var anchor := world_at(point)
	wheel(MOUSE_BUTTON_WHEEL_UP, point, 0.25)
	check(camera.target_zoom.x > 2.0 and camera.target_zoom.x < 2.1 and camera.zoom.x == 2.0, "fractional wheel deltas request gentle animated zoom")
	var target := camera.target_zoom
	wheel(MOUSE_BUTTON_WHEEL_UP, point, 0.25, false)
	check(camera.target_zoom == target, "wheel release does not apply zoom twice")
	for _frame in range(60):
		camera._process(1.0 / 60.0)
		check(world_at(point).distance_to(anchor) < 0.02, "the cursor's world point stays fixed throughout zoom")
	gesture(Vector2(0, 8), point)
	check(camera.target_zoom.x < target.x, "macOS precise scroll gestures zoom out")
	settle()
	pinch(1.25, point)
	check(camera.target_zoom.x > camera.zoom.x, "trackpad pinch zooms in")
	settle()
	check(world_at(point).distance_to(anchor) < 0.02, "scroll and pinch share the same world anchor")
	target = camera.target_zoom
	pinch(0.0, point)
	pinch(NAN, point)
	check(camera.target_zoom == target, "invalid gesture factors cannot corrupt the view")
	wheel(MOUSE_BUTTON_WHEEL_UP, point, 0.0)
	wheel(MOUSE_BUTTON_WHEEL_UP, point, NAN)
	check(camera.target_zoom == target, "zero and invalid wheel deltas do not add a zoom step")
	for _step in range(50):
		wheel(MOUSE_BUTTON_WHEEL_DOWN, point)
	settle()
	check(camera.zoom.x == camera.minimum_zoom, "zoom out stops at the overview limit")
	for _step in range(50):
		wheel(MOUSE_BUTTON_WHEEL_UP, point)
	settle()
	check(camera.zoom.x == camera.maximum_zoom, "zoom in stops at the detail limit")
	reset_view()
	send_key(KEY_PLUS, true, KEY_EQUAL, KEY_MASK_SHIFT)
	send_key(KEY_PLUS, false, KEY_EQUAL)
	check(camera.target_zoom.x > 2.0, "keyboard '+' works with Shift")
	reset_view()
	send_key(KEY_MINUS, true)
	send_key(KEY_MINUS, false)
	check(camera.target_zoom.x < 2.0, "keyboard '-' zooms out")

	# Native trackpad scroll with sideways drift and a momentum tail must remain
	# one monotonic zoom at different frame rates, with no hidden pan mode.
	var middle := root.get_visible_rect().size * 0.5
	for fps in [30, 60, 144]:
		reset_view()
		var previous := camera.zoom.x
		for frame in range(90):
			var vertical := -4.0 * exp(-float(frame) / 12.0) if frame < 60 else 0.0
			gesture(Vector2(3.0 * sin(frame), vertical), middle, bool(frame % 2))
			camera._process(1.0 / fps)
			check(camera.zoom.x >= previous - 0.00001 and camera.position.is_zero_approx(), "trackpad momentum zoom stays monotonic without sideways oscillation")
			previous = camera.zoom.x
		check(camera.zoom.x > 2.4, "small continuous trackpad deltas accumulate at " + str(fps) + " FPS")
	reset_view()
	wheel(MOUSE_BUTTON_WHEEL_LEFT, point)
	wheel(MOUSE_BUTTON_WHEEL_RIGHT, point)
	gesture(Vector2(40, 0), point, true)
	settle()
	check(camera.position.is_zero_approx() and camera.zoom.x == 2.0, "horizontal scrolling does not shake or pan the world")
	wheel(MOUSE_BUTTON_WHEEL_UP, middle, 0.25, true, true)
	check(camera.target_zoom.x > 2.0 and camera.position.is_zero_approx(), "Shift-wheel retains normal zoom behavior")
	var original_size := root.size
	for window_size in [Vector2i(960, 600), Vector2i(1920, 1200)]:
		root.size = window_size
		await settle_window()
		reset_view()
		gesture(Vector2(3, -8), middle, true)
		check(is_equal_approx(camera.target_zoom.x, 2.0 * exp(8.0 * camera.gesture_zoom_sensitivity)), "trackpad zoom sensitivity is unchanged by Retina/window stretch; size=%s zoom=%s focused=%s native_focus=%s" % [root.size, camera.target_zoom, camera._window_focused, root.has_focus()])
		settle()
		reset_view()
		wheel(MOUSE_BUTTON_LEFT, point)
		motion(Vector2(80, -40), point + Vector2(80, -40))
		wheel(MOUSE_BUTTON_LEFT, point, 1.0, false)
		check(camera.position.is_equal_approx(Vector2(-40, 20)), "plain click-drag compensates for window stretch and Retina scale; size=%s position=%s focused=%s native_focus=%s" % [root.size, camera.position, camera._window_focused, root.has_focus()])
	root.size = original_size
	await settle_window()
	reset_view()
	var clicks_before := clicked_points.size()
	anchor = world_at(point)
	wheel(MOUSE_BUTTON_LEFT, point)
	motion(Vector2(1, 1), point + Vector2(1, 1))
	wheel(MOUSE_BUTTON_LEFT, point + Vector2(1, 1), 1.0, false)
	check(camera.position.is_zero_approx() and clicked_points.size() == clicks_before + 1 and clicked_points.back().distance_to(anchor) < 0.02,
		"a slightly jittery click uses the pressed world point without panning")
	clicks_before = clicked_points.size()
	wheel(MOUSE_BUTTON_LEFT, point)
	motion(Vector2.ZERO, point + Vector2(80, -40), 0)
	check(camera.position.is_equal_approx(Vector2(-40, 20)), "plain left-drag follows the pointer at the current zoom: " + str(camera.position))
	wheel(MOUSE_BUTTON_LEFT, point, 1.0, false)
	stopped = camera.position
	motion(Vector2(80, -40), point, 0)
	check(camera.position == stopped and clicked_points.size() == clicks_before, "a completed drag never emits an editor click or follows unpressed motion")
	wheel(MOUSE_BUTTON_MIDDLE, point)
	motion(Vector2(20, 10), point + Vector2(20, 10), MOUSE_BUTTON_MASK_MIDDLE)
	check(camera.position.is_equal_approx(stopped - Vector2(10, 5)), "middle-button drag works without a keyboard: " + str(camera.position))
	wheel(MOUSE_BUTTON_MIDDLE, point, 1.0, false)
	stopped = camera.position
	motion(Vector2(20, 10), point, 0)
	check(camera.position == stopped, "released mouse buttons stop dragging")
	reset_view()
	wheel(MOUSE_BUTTON_WHEEL_UP, point)
	camera._process(1.0 / 60.0)
	wheel(MOUSE_BUTTON_LEFT, point)
	var drag_zoom := camera.zoom.x
	gesture(Vector2(0, -8), point)
	pinch(1.5, point)
	motion(Vector2(80, -40), point + Vector2(80, -40))
	camera._process(0.1)
	check(camera.zoom.x == drag_zoom, "dragging stops pending zoom and suppresses concurrent scroll/pinch")
	stopped = camera.position
	wheel(MOUSE_BUTTON_LEFT, point, 1.0, false, false, true)
	motion(Vector2(20, 10), point, 0)
	check(camera.position == stopped and clicked_points.size() == clicks_before, "a canceled button release stops the drag without an edit")

	send_key(KEY_D, true)
	camera._process(0.1)
	camera._on_focus_exited()
	stopped = camera.position
	camera._process(0.1)
	camera._on_focus_entered()
	camera._process(0.1)
	send_key(KEY_D, false)
	check(camera.position == stopped, "switching away and back cannot leave a stuck movement key")
	reset_view()
	wheel(MOUSE_BUTTON_MIDDLE, point)
	camera._on_focus_exited()
	camera._on_focus_entered()
	motion(Vector2(20, 10), point, MOUSE_BUTTON_MASK_MIDDLE)
	wheel(MOUSE_BUTTON_MIDDLE, point, 1.0, false)
	check(camera.position.is_zero_approx(), "focus loss also cancels mouse drags")
	await check_drag_inertia(point)

	for level in [1.0, 2.35, 6.0]:
		reset_view(level)
		for destination in [Vector2(-100000, -100000), Vector2(100000, 100000)]:
			camera.position = destination
			camera._process(0.1)
			var half_view := root.get_visible_rect().size * 0.5 / camera.zoom
			var visible_center := center()
			check(visible_center.x >= half_view.x - 0.01 and visible_center.y >= half_view.y - 0.01, "top/left bounds hold at every zoom")
			check(visible_center.x <= 2048 - half_view.x + 0.01 and visible_center.y <= 2048 - half_view.y + 0.01, "bottom/right bounds hold at every zoom")
	camera.configure(16)
	camera._process(0.1)
	check(center().is_equal_approx(Vector2(64, 64)), "world smaller than viewport stays centered")
	camera.configure(256)
	reset_view()
	camera.position = Vector2(100, 100)
	send_key(KEY_HOME, true)
	send_key(KEY_HOME, false)
	check(camera.position.is_zero_approx(), "Home returns to the map center")

	camera.set_process(true)
	var before := center()
	send_key(KEY_D, true)
	await create_timer(0.15).timeout
	send_key(KEY_D, false)
	await create_timer(0.25).timeout
	check(center().x > before.x + 20.0, "normal frame processing moves and brakes the visible camera: " + str(center() - before))
	print("CAMERA_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
