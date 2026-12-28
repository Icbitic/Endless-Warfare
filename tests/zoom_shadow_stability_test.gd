extends SceneTree

# Compare the same native world pixels through fractional zooms, reversals,
# allocation changes and floating origins. Freeze weather, not its lighting.
const PATCH = Rect2i(1376, 1560, 112, 112)
const WIDTHS = [60.0, 60.05, 60.1, 60.15, 60.2, 60.1, 60.0, 100.0, 150.0, 167.9, 168.0, 168.5, 167.9, 168.5, 200.0, 167.9, 60.0]
var directory = "res://builds/validation/zoom_shadow_stability_test"
var view: SubViewport
var renderer: WorldRenderer
var failures = 0
var records = []

func _initialize(): call_deferred("run")

func check(value: bool, message: String):
	if not value:
		failures += 1
		push_error("ZOOM_SHADOW: " + message)

func settle():
	var deadline = Time.get_ticks_msec() + 90000
	await process_frame
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "world and lighting workers settle")
	for frame in range(3):
		await process_frame
		RenderingServer.force_draw(false)

func pose(width: float):
	var scale = view.size.x / (width * 8.0)
	renderer.scale = Vector2.ONE * scale
	renderer.position = Vector2(view.size) * 0.5 - Vector2(177, 201) * 8.0 * scale
	renderer._process(0.0)

func native_image() -> Image:
	var pass_view = renderer._foliage_pass
	var image = pass_view.viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image.get_region(Rect2i((PATCH.position - Vector2i(pass_view._last_rect.position)) * WorldTypes.PIXELS_PER_UNIT, PATCH.size * WorldTypes.PIXELS_PER_UNIT))

func compare(a: Image, b: Image) -> Dictionary:
	var aa = a.get_data()
	var bb = b.get_data()
	var changed = 0
	var over3 = 0
	var maximum = 0
	var total = 0
	for i in range(0, aa.size(), 4):
		var m = 0
		for c in range(3):
			var delta = absi(int(aa[i + c]) - int(bb[i + c]))
			m = maxi(m, delta)
			total += delta
		changed += int(m > 0)
		over3 += int(m > 3)
		maximum = maxi(maximum, m)
	return {"changed": changed, "over3": over3, "maximum": maximum,
		"mean": float(total) / (a.get_width() * a.get_height() * 3)}

func run():
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	# Keep every native art sample through the full zoom sweep. The renderer
	# also supports wider views with a smaller raster when the screen is small.
	view.size = Vector2i(2688, 1680)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = true
	renderer.cloud_speed = 16.0 # Exercise drifting clouds as well as fixed-time zoom.
	renderer.overview_enabled = false
	renderer.set_process(false)
	view.add_child(renderer)
	renderer.set_animation_time(48.0)
	renderer.set_presentation_parameter("prop_motion_enabled", false)
	var world = IslandFixture.survey().world
	var snapshot = world.snapshot()
	renderer.bind_world(world)
	# Start with the widest shadow allocation, as happens after zooming out.
	pose(200.0)
	await settle()
	var pass_view = renderer._foliage_pass
	var reference_sun = renderer.sun_slope
	var cases = [
		{"name": "ground", "relative": false, "cloud": false, "fog": false},
		{"name": "cloud", "relative": false, "cloud": true, "fog": false},
		{"name": "floating-ground", "relative": true, "cloud": false, "fog": false},
		{"name": "floating-cloud", "relative": true, "cloud": true, "fog": false},
		{"name": "low-sun", "relative": true, "cloud": false, "fog": false, "sun": Vector2(0.96, -5.1)},
		{"name": "air", "relative": false, "cloud": true, "fog": true}]
	for fixture in cases:
		pass_view.camera_relative = fixture.relative
		renderer.sun_slope = fixture.get("sun", reference_sun)
		renderer.cloud_shadows = fixture.cloud
		renderer.volumetric_lighting = fixture.fog
		var baseline: Image
		var previous: Image
		var worst = {"maximum": 0, "over3": 0}
		var adjacent_max = 0
		var previous_rect = Rect2()
		var allocations = 0
		var native_targets = []
		var index = 0
		for width in WIDTHS:
			pose(width)
			await settle()
			check(pass_view._art_stride == 1, "native comparison retains the source pixel grid")
			var image = native_image()
			if not baseline:
				baseline = image
				image.save_png(directory.path_join(fixture.name + "-first.png"))
			var result = compare(baseline, image)
			if previous: adjacent_max = maxi(adjacent_max, compare(previous, image).maximum)
			worst.maximum = maxi(worst.maximum, result.maximum)
			worst.over3 = maxi(worst.over3, result.over3)
			# The close zoom sequence fits the same allocation; it must retain
			# every pigment, shadow and fog byte rather than merely look similar.
			if index <= 6: check(result.changed == 0, fixture.name + " keeps exact pixels for small zoom steps and reversals")
			# At 168 cells, a source pixel is a screen pixel. Passing this
			# scale in either direction should only crop the existing targets.
			# The far end of the native range needs more room, but the
			# sample interval in the mirror must remain unchanged.
			if width >= 150.0:
				var targets = [pass_view.viewport.size, pass_view.viewport.msaa_3d,
					pass_view.water_reflection_pass.viewport.size]
				if native_targets.is_empty(): native_targets = targets
				if width == 200.0:
					check(targets[0].x > native_targets[0].x and targets[1] == native_targets[1],
						fixture.name + " reserves the widest crop for the end of the native range")
					check(targets[0] * native_targets[2] == native_targets[0] * targets[2],
						fixture.name + " preserves reflection density across the wider crop")
				else:
					check(targets == native_targets, fixture.name + " reuses scene and reflection targets through 1:1")
			allocations += int(pass_view._last_rect != previous_rect)
			previous_rect = pass_view._last_rect
			previous = image
			index += 1
		if not fixture.fog:
			# Rebasing float32 shadow coordinates can move a handful of exact
			# edge ties. Match the existing shadow_zoom_test's four-pixel bound;
			# ordinary island coordinates also retain the low-amplitude bound.
			check(worst.over3 <= 4, fixture.name + " keeps shadow-edge changes within four native pixels")
			if not fixture.relative or fixture.has("sun"): check(worst.maximum <= 3, fixture.name + " has no light/dark shadow flips")
		else:
			# Froxel integration can change slightly over a large view change;
			# this must remain a low-amplitude wash, not a binary shadow flip.
			check(adjacent_max <= 10, "volumetric integration has no high-contrast zoom pulses")
		check(compare(baseline, previous).changed == 0, fixture.name + " returns to the identical view")
		var result = {"name": fixture.name, "maximum_error": worst.maximum,
			"high_contrast_pixels": worst.over3, "maximum_adjacent_error": adjacent_max,
			"samples": WIDTHS.size(), "native_allocations": allocations}
		records.append(result)
		print("ZOOM_SHADOW_CASE ", JSON.stringify(result))
	# Preserve actual weather, directional receiving and coloured light.
	var original = native_image()
	renderer.set_animation_time(96.0)
	await settle()
	check(compare(original, native_image()).changed > 100, "clouds and volumetric lighting still animate")
	renderer.sun_color = Color("ffbb77")
	renderer.sun_energy = 0.4
	await settle()
	check(compare(original, native_image()).changed > 100, "sun colour and strength stay dynamic")
	var local_raster = pass_view._last_rect
	renderer.sun_slope = Vector2(0.7, -0.8)
	check(pass_view._last_rect == local_raster, "local sun movement keeps the native camera layout")
	await settle()
	check(compare(original, native_image()).changed > 100, "directional sun shadows stay dynamic")
	check(pass_view.atmosphere.report().enabled, "volumetric lighting remains enabled")
	pose(24.0)
	await settle()
	check(pass_view.viewport.size == Vector2i(pass_view._last_rect.size * WorldTypes.PIXELS_PER_UNIT),
		"close animated detail and cast shadows share one sample per artwork pixel")
	await _check_subpixel_pan()
	await _check_moving_sun()
	check(world.snapshot() == snapshot, "zoom sampling never edits the world or artwork")
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify({
		"failures": failures, "renderer": RenderingServer.get_current_rendering_method(),
		"records": records, "native_cell": WorldTypes.CELL_PIXELS,
		"atmosphere": pass_view.atmosphere.report()}, "\t") + "\n")
	print("ZOOM_SHADOW_RESULT ", "PASS" if failures == 0 else "FAIL", " ", failures)
	quit(0 if failures == 0 else 1)

func _check_subpixel_pan() -> void:
	# Exercise the actual preview size as well as the full native grid above.
	# An eighth-pixel pan should reveal part of a dark line, never switch a
	# whole column of leaves at once.
	view.size = Vector2i(960, 600)
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.volumetric_lighting = false
	renderer.water_effects = false
	var native_width = float(view.size.x) / WorldTypes.CELL_PIXELS
	for width in [60.0, 75.0, 80.0, 105.0, 120.0, 150.0, 180.0]:
		pose(width)
		await settle()
		var center = renderer.position
		var raster = renderer._foliage_pass.viewport.size
		# Look through a real sample at the ground. A ray landing on a
		# shared corner makes rows of leaves alternate during a slow pan.
		var camera = renderer._foliage_pass.camera
		var sample = Vector2(raster) * 0.5 + Vector2.ONE * 0.5
		var origin = camera.project_ray_origin(sample)
		var ray = camera.project_ray_normal(sample)
		var ground = origin - ray * (origin.y / ray.y)
		var native = Vector2(ground.x, ground.z / FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.PIXELS_PER_UNIT
		var stride = renderer._foliage_pass._art_stride
		var centre_distance = 0.0 if stride == floorf(stride) else 0.25
		var phase = (native - native.floor() - Vector2.ONE * 0.5).abs()
		check(phase.distance_to(Vector2.ONE * centre_distance) < 0.005,
			"raster samples inside native texels at width %s, got %s" % [width, native])
		check(absf(stride - width / native_width) <= 0.251, "raster follows projected texel spacing")
		# Compare the entire visible frame with a full draw, including
		# pixels at the outer edge where the composite spans two texels.
		var clipped = view.get_texture().get_image()
		var caster = renderer._foliage_pass.mesh_objects.prop_batch.shadow_material
		var extent: Vector4 = caster.get_shader_parameter("shadow_extent")
		check(extent.x > 0.0, "full shadow grid uses a bounded receiver window")
		caster.set_shader_parameter("shadow_extent", Vector4.ZERO)
		renderer._foliage_pass.hold_native_view()
		RenderingServer.force_draw(false)
		caster.set_shader_parameter("shadow_extent", extent)
		check(clipped.get_data() == view.get_texture().get_image().get_data(),
			"clipping terrain and shadow casters never changes a displayed pixel at width %s" % width)
		var area = Rect2i(380, 200, 200, 160)
		var first = view.get_texture().get_image().get_region(area)
		var previous = first
		var worst = 0
		for step in range(1, 9):
			renderer.position = center - Vector2(step / 8.0, 0)
			renderer._process(0.0)
			check(renderer._foliage_pass.viewport.size == raster, "panning keeps a fixed raster at width %s" % width)
			RenderingServer.force_draw(false)
			var current = view.get_texture().get_image().get_region(area)
			worst = maxi(worst, compare(previous, current).maximum)
			previous = current
		check(worst < 52, "pan over ink stays continuous at width %s (peak %d)" % [width, worst])
		check(compare(first, previous).changed > 100, "pan includes visible detail at width %s" % width)
		var overlap = Rect2i(0, 0, area.size.x - 1, area.size.y)
		var expected = first.get_region(Rect2i(Vector2i.RIGHT, overlap.size))
		var drift = compare(expected, previous.get_region(overlap))
		print("INK_PAN ", width, " peak ", worst, " drift ", JSON.stringify(drift))
		check(drift.maximum <= 3, "one pixel of travel preserves the picture at width %s" % width)

func _check_moving_sun() -> void:
	# At the gameplay clock rate a shadow advances less than a pixel per
	# tick here. Repeated dark/light flips betray a rotating sample grid.
	renderer._foliage_pass.camera_relative = true
	renderer.set_presentation_parameter("environment_debug", 1)
	pose(60.0)
	await settle()
	var prior = PackedByteArray()
	var flips = PackedByteArray()
	var changes = 0
	var repeated = 0
	for tick in range(24):
		var days = 24.35 + tick * 0.2 / WorldGeography.DAY_SECONDS
		renderer.set_solar_direction(WorldGeography.solar(Vector2(2976, 672), days).direction)
		renderer._process(0.0)
		await process_frame
		RenderingServer.force_draw(false)
		var pixels = native_image().get_data()
		if prior.is_empty():
			flips.resize(pixels.size() / 4)
		else:
			for index in range(flips.size()):
				if (pixels[index * 4] >= 128) == (prior[index * 4] >= 128): continue
				changes += 1
				flips[index] += 1
				if flips[index] == 2: repeated += 1
		prior = pixels
	print("MOVING_SUN changes=", changes, " pixels_reversing=", repeated)
	check(changes > 100, "the advancing sun still moves the cast silhouette")
	check(repeated * 10 < changes, "shadow boundaries advance without repeated light/dark reversals")
