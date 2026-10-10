extends SceneTree

# Compare the production 3D terrain composite with the authored 2D atlas while
# zooming and gliding. Static captures miss odd/even and fractional-pan wobble.
var failures := 0
var view: SubViewport
var reference: SubViewport
var camera: WorldCamera
var renderer: WorldRenderer
var atlas_renderer: WorldRenderer

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("CAMERA_RENDER: " + message)

func make_view() -> SubViewport:
	var result := SubViewport.new()
	result.size = Vector2i(640, 400)
	result.snap_2d_transforms_to_pixel = true
	result.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(result)
	return result

func make_renderer(parent: SubViewport, spatial: bool, world: WorldData) -> WorldRenderer:
	var result: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	result.volumetric_foliage = spatial
	result.procedural_grass = false
	result.foliage_lighting = false
	result.environmental_animation = false
	result.water_effects = false # Isolate camera sampling from water styling.
	result.cloud_shadows = false
	result.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	parent.add_child(result)
	result.bind_world(world)
	return result

func _run():
	if DisplayServer.get_name() == "headless":
		push_error("Camera pixel checks require a graphical renderer")
		quit(1)
		return
	var world := WorldData.new(64, 17)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
			if (x + y) % 3 != 0:
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	world.notifications_enabled = true
	view = make_view()
	reference = make_view()
	camera = load("res://game_world/camera.tscn").instantiate()
	view.add_child(camera)
	camera.configure(64)
	camera.set_process(false)
	# Native activation may arrive after the first render and cancel a zoom.
	# This fixture advances the camera explicitly; focus/input cancellation is
	# verified separately in camera_test.gd and desktop_controls_test.gd.
	camera.get_window().focus_exited.disconnect(camera._on_focus_exited)
	camera.get_window().focus_entered.disconnect(camera._on_focus_entered)
	camera.set_process_input(false)
	camera.set_process_unhandled_input(false)
	renderer = make_renderer(view, true, world)
	atlas_renderer = make_renderer(reference, false, world)
	var deadline := Time.get_ticks_msec() + 8000
	while not renderer.is_idle() or not atlas_renderer.is_idle():
		await process_frame
		if Time.get_ticks_msec() > deadline:
			check(false, "fixture streaming settles")
			quit(1)
			return
	renderer.set_process(false)
	atlas_renderer.set_process(false)
	var odd := 0
	var even := 0
	var compared := 0
	var maximum_mismatches := 0
	for phase in range(4):
		if phase < 2:
			camera._request_zoom(pow(1.18, 1.0 if phase == 0 else -1.0), Vector2(389, 227))
		else:
			camera._inertia_velocity = Vector2(640, -160) * (1.0 if phase == 2 else -1.0)
		var before := camera.position
		var destination := camera.target_zoom.x
		for frame in range(40):
			# This fixture tests rendering even when desktop automation changes
			# the foreground app; native focus cancellation has its own input tests.
			camera._window_focused = true
			camera._process(1.0 / 60.0)
			renderer._process(0.0)
			reference.canvas_transform = view.canvas_transform
			atlas_renderer._process(0.0)
			await process_frame
			RenderingServer.force_draw(false)
			var pass_view := renderer._foliage_pass
			var rect: Rect2 = pass_view._last_rect
			var drawn_origin := pass_view.display.position + pass_view.display.get_rect().position
			check(drawn_origin.is_equal_approx(rect.position), "rendered pixel grid remains fixed as viewport dimensions change")
			odd += int(int(rect.size.x) % 2 != 0 or int(rect.size.y) % 2 != 0)
			even += int(int(rect.size.x) % 2 == 0 and int(rect.size.y) % 2 == 0)
			var actual := view.get_texture().get_image()
			var expected := reference.get_texture().get_image()
			var inverse := view.canvas_transform.affine_inverse()
			# Pixel snapping rounds the composite and individual atlas chunks in
			# screen space. Their texel ties can differ by at most half a screen pixel.
			var edge_margin := 0.5 / camera.zoom.x + 0.01
			var mismatches := 0
			for y in range(20, 380, 4):
				for x in range(20, 620, 4):
					var world_point := inverse * (Vector2(x, y) + Vector2(0.5, 0.5))
					var fraction := world_point - world_point.floor()
					# Compare opaque interiors, including the floor checker pattern.
					if fraction.x < edge_margin or fraction.x > 1.0 - edge_margin or fraction.y < edge_margin or fraction.y > 1.0 - edge_margin:
						continue
					compared += 1
					mismatches += int(actual.get_pixel(x, y) != expected.get_pixel(x, y))
			maximum_mismatches = maxi(maximum_mismatches, mismatches)
			if mismatches > 0:
				check(false, "camera phase %d frame %d has %d displaced terrain pixels" % [phase, frame, mismatches])
				# One pair is sufficient to diagnose the failure without flooding disk.
				actual.save_png("/tmp/endless-camera-actual.png")
				expected.save_png("/tmp/endless-camera-expected.png")
				break
		check(is_equal_approx(camera.zoom.x, destination), "each rendered zoom sequence reaches its target")
		if phase >= 2:
			check(camera.position.distance_to(before) > 30.0 and camera._inertia_velocity.is_zero_approx(), "rendered glide moves across fractional pixels and settles")
	check(odd > 0 and even > 0 and compared > 10000, "zoom regression includes odd/even viewport sizes and visible terrain")
	print("CAMERA_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; compared=", compared, "; max_mismatches=", maximum_mismatches, "; odd=", odd, "; even=", even)
	quit(0 if failures == 0 else 1)
