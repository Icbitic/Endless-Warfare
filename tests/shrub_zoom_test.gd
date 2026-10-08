extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String
var sites: Array[Vector2i] = []

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHRUB_ZOOM: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "renderer settles")

func capture() -> Image:
	await process_frame
	RenderingServer.force_draw(false)
	var pass_view = renderer._foliage_pass
	var image = pass_view.viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image.get_region(Rect2i(Vector2i(128, 128) - Vector2i(pass_view._last_rect.position), Vector2i(256, 256)))

func differences(first: Image, second: Image) -> Vector3i:
	var count = 0
	var crown_pixels = 0
	var largest_crown_change = 0
	for site in sites:
		var site_crown = 0
		var local = site * 8 - Vector2i(128, 128)
		for y in range(local.y - 8, local.y + 8):
			for x in range(local.x - 4, local.x + 12):
				var a = first.get_pixel(x, y)
				var b = second.get_pixel(x, y)
				if a != b:
					count += 1
					if a.g > a.r * 1.1 or b.g > b.r * 1.1:
						site_crown += 1
		crown_pixels += site_crown
		largest_crown_change = maxi(largest_crown_change, site_crown)
	return Vector3i(count, crown_pixels, largest_crown_change)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://shrub-zoom"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(800, 800)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var world = WorldData.new(64, 29)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
			world.set_cell(x, y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	for y in [21, 28, 35, 42]:
		for x in [21, 28, 35, 42]:
			sites.append(Vector2i(x, y))
			world.set_cell(x, y, 5, WorldTypes.Tile.BUSH)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.wind_strength = 0.0
	renderer.procedural_grass = false
	renderer.set_animation_time(0.0)
	viewport.add_child(renderer)
	renderer.bind_world(world)
	await settle()
	for fixture in [
		{"shadows": false, "sun": Vector2(-0.7, -0.8), "wind": 0.0},
		{"shadows": true, "sun": Vector2(-0.7, -0.8), "wind": 0.0},
		{"shadows": true, "sun": Vector2(0.7, -0.8), "wind": 0.0},
		{"shadows": true, "sun": Vector2(-0.85, 0.35), "wind": 0.0},
		{"shadows": true, "sun": Vector2(-0.7, -0.8), "wind": 1.0}]:
		var shadows: bool = fixture.shadows
		renderer.sun_slope = fixture.sun
		renderer.wind_strength = fixture.wind
		renderer.set_animation_time(4.0)
		renderer._foliage_pass.sun.shadow_enabled = shadows
		var baseline: Image
		var maximum = 0
		var crown_max = 0
		var per_bush_max = 0
		var total = 0
		for index in range(72):
			var zoom = 1.1 + index * 0.023
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(400, 400) - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
			await settle()
			var frame = await capture()
			if index == 0:
				baseline = frame
				frame.save_png(directory.path_join("baseline-%s.png" % shadows))
			var changed = differences(baseline, frame)
			total += changed.x
			crown_max = maxi(crown_max, changed.y)
			per_bush_max = maxi(per_bush_max, changed.z)
			if changed.x > maximum:
				maximum = changed.x
				frame.save_png(directory.path_join("worst-%s.png" % shadows))
		# A few real self-shadow boundary pixels may move as the sun atlas
		# refits. A substantial part of a crown must never switch shade at once.
		check(maximum == 0 if not shadows else crown_max <= 32 and per_bush_max <= 4, "zoom preserves crown lighting without self-shadow flashes")
		print("SHRUB_ZOOM_SAMPLE shadows=", shadows, " sun=", fixture.sun, " wind=", fixture.wind, " max_changed_pixels=", maximum, " crown_pixels=", crown_max, " max_per_crown=", per_bush_max, " total=", total)
	print("SHRUB_ZOOM_RESULT: ", "PASS" if failures == 0 else "FAIL", "; ", directory)
	quit(0 if failures == 0 else 1)
