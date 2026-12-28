extends SceneTree
const NativeCapture = preload("res://tests/support/native_capture.gd")

# Compare the same native world pixels, before the zoomed 2D composite. With
# wind/time frozen, changing magnification must not redraw the shadow shape.
const PATCH = Rect2i(216, 216, 112, 88)
# At coverage edges the shadow map can round across four square world units.
# Measure that same projected area when the receiver draws two texels per axis.
const EDGE_AREA_TEXELS = 4 * WorldTypes.PIXELS_PER_UNIT * WorldTypes.PIXELS_PER_UNIT
var failures = 0
var renderer: WorldRenderer
var view: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHADOW_ZOOM: " + message)

func settle() -> void:
	check(await NativeCapture.settle(self, renderer), "native fixture and requested camera settle")

func capture() -> Image:
	await process_frame
	RenderingServer.force_draw(false)
	var pass_view = renderer._foliage_pass
	var image = pass_view.viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	var density = WorldTypes.PIXELS_PER_UNIT / pass_view._art_stride
	return image.get_region(Rect2i((PATCH.position - Vector2i(pass_view._last_rect.position)) * density, PATCH.size * density))

# Wider cameras render several art pixels per sample. Compare each grid with
# its own first capture, including when a wheel reversal returns to it.
func drift(baselines: Dictionary, frame: Image) -> int:
	var size = frame.get_size()
	if not baselines.has(size):
		check(frame.get_used_rect().has_area(), "the native patch contains terrain")
		baselines[size] = frame
	return changed(baselines[size], frame)

func changed(first: Image, second: Image) -> int:
	var count = 0
	for y in range(first.get_height()):
		for x in range(first.get_width()):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://shadow-zoom"
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(1280, 800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var world = WorldData.new(96, 29)
	world.notifications_enabled = false
	for y in range(96):
		for x in range(96):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	for x in range(27, 40):
		world.set_cell(x, 32, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for y in range(27, 38):
		world.set_cell(34, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.set_cell(29, 29, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.set_cell(37, 29, WorldTypes.Layer.PLANT, WorldTypes.Tile.BUSH)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	renderer.procedural_grass = false
	renderer.set_animation_time(0.0)
	view.add_child(renderer)
	renderer.bind_world(world)
	renderer.set_presentation_parameter("environment_debug", 1)
	await settle()
	for fixture in [{"relative": false, "clouds": false}, {"relative": true, "clouds": false}, {"relative": true, "clouds": true}]:
		var relative: bool = fixture.relative
		renderer._foliage_pass.camera_relative = relative
		renderer.cloud_shadows = fixture.clouds
		if fixture.clouds:
			renderer.cloud_scale = 96.0
			renderer.cloud_height = 64.0
			renderer.cloud_coverage = 1.0
		for slope in [Vector2(-0.7, -0.8), Vector2(0.7, -0.8)]:
			renderer.sun_slope = slope
			var baselines = {}
			var worst = 0
			var adjacent_worst = 0
			var previous: Image
			for index in range(80):
				var zoom = 1.0 + index * 5.0 / 79.0
				renderer.scale = Vector2.ONE * zoom
				renderer.position = Vector2(view.size) * 0.5 - Vector2(272, 260) * zoom + Vector2(0.3, 0.7)
				await settle()
				var frame = await capture()
				if index == 0:
					frame.save_png(directory.path_join("baseline-%s-%s-%s.png" % [relative, fixture.clouds, slope.x]))
				var differences = drift(baselines, frame)
				if differences > worst:
					worst = differences
					frame.save_png(directory.path_join("worst-%s-%s-%s.png" % [relative, fixture.clouds, slope.x]))
				if previous and previous.get_size() == frame.get_size():
					adjacent_worst = maxi(adjacent_worst, changed(previous, frame))
				previous = frame
			print("SHADOW_ZOOM_SAMPLE relative=", relative, " clouds=", fixture.clouds, " sun=", slope, " max_changed=", worst, " max_adjacent=", adjacent_worst)
			check(worst <= EDGE_AREA_TEXELS, "frozen shadow differences are confined to the allowed projected edge area")
	# Exercise real wheel events and the camera's eased, cursor-anchored motion.
	# Read native pixels so ordinary nearest-filtered screen scaling is excluded.
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	var camera = WorldCamera.new()
	view.add_child(camera)
	camera.configure(0)
	camera.set_process(false)
	camera.set_process_input(false)
	camera.set_process_unhandled_input(false)
	camera.get_window().focus_exited.disconnect(camera._on_focus_exited)
	camera.get_window().focus_entered.disconnect(camera._on_focus_entered)
	camera.position = Vector2(272, 260)
	camera.force_update_scroll()
	await settle()
	var wheel_baselines = {}
	drift(wheel_baselines, await capture())
	var wheel_changes = 0
	var largest = Vector2i.ZERO
	var smallest = Vector2i(1280, 800)
	for button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		for click in range(14):
			var wheel = InputEventMouseButton.new()
			wheel.button_index = button
			wheel.pressed = true
			wheel.position = Vector2(650, 410)
			camera._window_focused = true
			camera._unhandled_input(wheel)
			for frame in range(3):
				camera._process(1.0 / 60.0)
				renderer._process(0.0)
				var image = await capture()
				wheel_changes = maxi(wheel_changes, drift(wheel_baselines, image))
				smallest = smallest.min(renderer._foliage_pass.viewport.size)
				largest = largest.max(renderer._foliage_pass.viewport.size)
	print("SHADOW_WHEEL_SAMPLE max_changed=", wheel_changes, " smallest_native_view=", smallest)
	check(wheel_changes <= EDGE_AREA_TEXELS, "cursor-anchored scrolling retains shadow silhouettes while easing and reversing")
	check(smallest.x < largest.x and smallest.y < largest.y, "zooming in reduces GPU render-target work while retaining stable overscan")
	print("SHADOW_ZOOM_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
