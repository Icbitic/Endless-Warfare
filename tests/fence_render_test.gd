extends SceneTree

# Real depth regression: grass behind wood stays behind; grass rooted in front
# can overlap its base. Both use the production chunk meshes and shaders.
const SCALE = 6.0
const FOOT = 200.0
var failures = 0
var viewport: SubViewport
var renderer: WorldRenderer
var wood: Dictionary[int, bool] = {}

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("FENCE_RENDER: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			return
	check(false, "fence fixture finishes streaming")

func capture() -> Image:
	for frame in range(3):
		await process_frame
		RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Fence depth checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://fence-render"
	DirAccess.make_dir_recursive_absolute(directory)
	var atlas: Image = load("res://asset/Tiles.png").get_image().get_region(Rect2i(384, 64, 64, 64))
	atlas.resize(512, 512, Image.INTERPOLATE_NEAREST)
	atlas.save_png(directory.path_join("native-fence-atlas.png"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(720, 360)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * SCALE
	renderer.position = Vector2(360, 220) - Vector2(184, FOOT) * SCALE
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.foliage_lighting = false
	renderer.procedural_grass = false
	renderer.water_effects = false
	renderer.mud_detail_enabled = false
	viewport.add_child(renderer)
	# Keep wild rocks and ferns out of the individual rail ray samples.
	preload("res://tests/support/render_fixture.gd").isolate_authored_objects(renderer)
	renderer.set_presentation_parameter("wind_strength", 0.0)
	renderer.set_presentation_parameter("meadow_enabled", false)
	renderer._foliage_pass.sun.shadow_enabled = false
	var world = WorldData.new(64, 42)
	world.notifications_enabled = false
	for cy in range(2):
		for cx in range(2):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(cx, cy)] = chunk
	for x in range(16, 30):
		world.set_cell(x, 24, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for y in range(17, 30):
		world.set_cell(23, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.notifications_enabled = true
	renderer.bind_world(world)
	await settle()
	var compiled = renderer._visuals.texture.get_image()
	var visual = world.content.visual_for(WorldTypes.Tile.FENCE)
	for options in renderer._visuals.layers[visual.atlas_layer][visual.source].lookup:
		for region: Rect2 in options:
			var drawing = compiled.get_region(Rect2i(region))
			for y in range(drawing.get_height()):
				for x in range(drawing.get_width()):
					var color = drawing.get_pixel(x, y)
					if color.a > 0.5:
						wood[color.to_rgba32()] = true
	var baseline = await capture()
	baseline.save_png(directory.path_join("fence-without-grass.png"))
	# Isolate actual shadow-map receivers, including the rail gap. Object
	# coverage alone would pass even if only the posts cast shadows.
	renderer.foliage_lighting = true
	renderer.sun_slope = Vector2(0.0, -0.9)
	renderer._foliage_pass.sun.shadow_enabled = true
	renderer.set_presentation_parameter("environment_debug", 1)
	var rail_shadows = await capture()
	rail_shadows.save_png(directory.path_join("fence-rail-shadows.png"))
	var runs = 0
	var previous = false
	var sample_x = int(renderer.position.x + 160.5 * SCALE)
	for y in range(int(renderer.position.y + FOOT * SCALE), int(renderer.position.y + (FOOT + 12) * SCALE)):
		var shaded = rail_shadows.get_pixel(sample_x, y).r > 0.99
		if shaded and not previous:
			runs += 1
		previous = shaded
	print("FENCE_RAIL_SHADOW_RUNS ", runs)
	check(runs == 2, "both horizontal rails cast separate shadows with daylight between them")
	for slope in [Vector2(-0.7, -0.8), Vector2(0.7, -0.8)]:
		renderer.sun_slope = slope
		var diagonal = await capture()
		diagonal.save_png(directory.path_join("fence-rail-shadows-%s.png" % slope.x))
		# Follow a ray from the centre of the left rail, not from a post.
		# The intervening transparent row must transmit sunlight at both angles.
		for source_y in [3.5, 4.5, 5.5]:
			var height = (7.0 - source_y) * FoliageChunkBuilder.HEIGHT_SCALE
			var projected = Vector2(161.5, FOOT - 1.0) - slope * height
			var pixel = Vector2i((renderer.position + projected * SCALE).floor())
			var shaded = diagonal.get_pixelv(pixel).r > 0.99
			print("FENCE_RAIL_RAY ", slope, " row=", source_y, " shaded=", shaded)
			check(shaded == (source_y != 4.5), "fence-aligned rail shadows retain their gap under diagonal sun")
		for source_y in [3.5, 4.5, 5.5]:
			var height = (7.0 - source_y) * FoliageChunkBuilder.HEIGHT_SCALE
			# Midway between two north/south posts, safely away from the T join.
			var projected = Vector2(188.0, 171.0) - slope * height
			var pixel = Vector2i((renderer.position + projected * SCALE).floor())
			var shaded = diagonal.get_pixelv(pixel).r > 0.99
			print("FENCE_VERTICAL_RAIL_RAY ", slope, " row=", source_y, " shaded=", shaded)
			check(shaded == (source_y != 4.5), "north/south rails cast connecting shadows with an open gap")
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer.set_presentation_parameter("environment_debug", 0)
	renderer.set_presentation_parameter("meadow_enabled", true)
	renderer.procedural_grass = true
	(await capture()).save_png(directory.path_join("fence-shadow-preview.png"))
	renderer.procedural_grass = false
	renderer.set_presentation_parameter("meadow_enabled", false)
	renderer.set_presentation_parameter("environment_debug", 0)
	renderer._foliage_pass.sun.shadow_enabled = false
	# Keep the unlit timber legible while settled snow stays on the exposed
	# top of the upper rail. Sample the centres of the three wood strips.
	var pass_3d := renderer._foliage_pass
	var saved_energy := pass_3d.sun_energy()
	var saved_colour := pass_3d.sun_colour()
	pass_3d.set_sun_radiance(Color.WHITE, 0.0)
	var evening = await capture()
	renderer.set_presentation_parameter("weather_snow_cover", 0.62)
	var frost = await capture()
	frost.save_png(directory.path_join("fence-evening-snow.png"))
	var start = renderer.position.y + (FOOT - 8.0) * SCALE
	var top = Vector2i(sample_x, int(start + 3.25 * SCALE))
	var face = Vector2i(sample_x, int(start + 3.75 * SCALE))
	var lower = Vector2i(sample_x, int(start + 5.25 * SCALE))
	check(evening.get_pixelv(top).r > evening.get_pixelv(face).r + 0.025,
		"the rail catches sky light with no direct sun")
	check(frost.get_pixelv(top).b > evening.get_pixelv(top).b + 0.15,
		"snow collects along the exposed rail")
	for p in [face, lower]:
		check(frost.get_pixelv(p) == evening.get_pixelv(p),
			"the upper rail shelters the wood below")
	renderer.set_presentation_parameter("weather_snow_cover", 0.0)
	pass_3d.set_sun_radiance(saved_colour, saved_energy)
	renderer.foliage_lighting = false
	renderer.procedural_grass = true
	# Diagnostic grass is blue, so the test identifies coverage independently
	# of normal meadow colours and leaves the wood shader untouched.
	renderer.set_presentation_parameter("environment_debug", 2)
	# Both short grass masks stay on the meadow plane, even at the foot of a post.
	set_tufts(FOOT + 1.0)
	var short_cover = await capture()
	set_tufts(FOOT - 1.0)
	var behind = await capture()
	behind.save_png(directory.path_join("grass-behind-fence.png"))
	set_tufts(FOOT + 5.0)
	var front = await capture()
	front.save_png(directory.path_join("grass-in-front-of-fence.png"))
	var wood_pixels = 0
	var behind_wood = 0
	var front_wood = 0
	var covered_wood = 0
	var behind_visible = 0
	var front_visible = 0
	for y in range(baseline.get_height()):
		for x in range(baseline.get_width()):
			var base = baseline.get_pixel(x, y)
			var back = behind.get_pixel(x, y)
			var fore = front.get_pixel(x, y)
			behind_visible += int(back.b > 0.9 and back.g < 0.1)
			front_visible += int(fore.b > 0.9 and fore.g < 0.1)
			if not wood.has(base.to_rgba32()):
				continue
			wood_pixels += 1
			covered_wood += int(short_cover.get_pixel(x, y) != base)
			behind_wood += int(back != base)
			front_wood += int(fore != base)
	check(wood_pixels > 1000 and behind_visible > 100 and front_visible > 100, "the fixture contains visible wood and overlapping grass")
	check(covered_wood == 0, "low grass pigment stays below the fence")
	check(behind_wood == 0, "grass behind the fence never covers its posts or rails")
	check(front_wood == 0, "short foreground grass leaves the base of the fence clear")
	# Save a normal-palette production capture as the review artifact.
	renderer.set_presentation_parameter("environment_debug", 0)
	renderer.set_presentation_parameter("meadow_enabled", true)
	var styled = await capture()
	styled.save_png(directory.path_join("fence-depth-preview.png"))
	print("FENCE_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; wood=", wood_pixels, "; behind_occlusion=", behind_wood, "; foreground_occlusion=", front_wood)
	quit(0 if failures == 0 else 1)

func set_tufts(root_y: float) -> void:
	var size = Vector2(7, 5.8)
	for coords in renderer._foliage_pass.chunks:
		var entry: Dictionary = renderer._foliage_pass.chunks[coords]
		var buffer = PackedFloat32Array()
		if coords == Vector2i.ZERO:
			for x in range(16, 30):
				var variant = Vector4(0.1, 0.5, 0.3, x % 2)
				FoliageChunkBuilder._append_instance(buffer,
					Vector3(x * 8 + 4, 0.08, root_y * FoliageChunkBuilder.GROUND_SCALE),
					Vector3(size.x, size.y * FoliageChunkBuilder.HEIGHT_SCALE, FoliageChunkBuilder.GROUND_SCALE), variant)
		entry.grass.multimesh.instance_count = buffer.size() / FoliageChunkBuilder.INSTANCE_FLOATS
		entry.grass.multimesh.buffer = buffer
