extends SceneTree

# Production height-aware receiving: a blade's base and tip must not share
# one rooted shadow lookup. Separate the fixed cast shadow from moving paint
# and grass receivers.
const AREA = Rect2i(144, 144, 192, 192)
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("MEADOW_RENDER: " + message)

func capture(time: float = 0.0, debug: int = 0) -> Image:
	renderer.set_animation_time(time)
	renderer.set_presentation_parameter("environment_debug", debug)
	for frame in range(3):
		await process_frame
		RenderingServer.force_draw(false)
	return viewport.get_texture().get_image()

func changed(first: Image, second: Image, area: Rect2i) -> int:
	var count = 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://meadow-render"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var world = WorldData.new(64, 29)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
	# Cover several patches of naturally sparse grass with the current compact
	# tree silhouettes, and leave the raised-blade probe to the west clear.
	for root_cell in [Vector2i(21,21), Vector2i(26,21), Vector2i(31,21), Vector2i(21,26), Vector2i(26,26), Vector2i(31,26), Vector2i(23,32), Vector2i(29,32)]:
		world.set_cell(root_cell.x, root_cell.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.position = Vector2(16, 16)
	renderer.procedural_grass = false
	renderer.island_ground_enabled = false # Isolate the meadow pigment/raised-shadow contract.
	renderer.cloud_shadows = false
	renderer.water_effects = false
	renderer.wind_strength = 0.0
	viewport.add_child(renderer)
	renderer._visuals.mesh_objects.details_enabled = false # Isolate raised short grass from cosmetic props.
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 15000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(renderer.is_idle(), "fixture settles")
	var presentation = renderer._foliage_pass
	renderer.foliage_lighting = false
	renderer.set_presentation_parameter("meadow_plain", true)
	var plain = await capture()
	var plain_error = 0.0
	var plain_samples = 0
	var flat_pigment = IslandGround.PALETTE[0]
	for y in range(32, 496, 2):
		for x in range(32, 496, 2):
			if AREA.grow(16).has_point(Vector2i(x + 16, y + 16)): continue
			var color = plain.get_pixel(x + 16, y + 16)
			plain_error = maxf(plain_error, maxf(absf(color.r - flat_pigment.r), maxf(absf(color.g - flat_pigment.g), absf(color.b - flat_pigment.b))))
			plain_samples += 1
	check(plain_samples > 40000 and plain_error <= 1.01 / 255.0, "pure meadow uses one base pigment")
	print("MEADOW_PLAIN: samples=", plain_samples, "; display_error=", plain_error * 255.0)
	renderer.foliage_lighting = true
	# At this angle, a known blocker shadows the blade foot but its tip rises
	# above the blocker's light ray. The production card/material do the work.
	var buffer = PackedFloat32Array()
	FoliageChunkBuilder._append_instance(buffer, Vector3(108, 0.08, 220 * FoliageChunkBuilder.GROUND_SCALE),
		Vector3(6.4, 4.4 * FoliageChunkBuilder.HEIGHT_SCALE, FoliageChunkBuilder.GROUND_SCALE), Vector4(0.1, 0.5, 0.2, 1))
	var blade = presentation._instances(presentation.grass_mesh, buffer, presentation.grass_material)
	blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var holder: Node3D = presentation.chunks[Vector2i.ZERO].node
	holder.add_child(blade)
	var blocker = MeshInstance3D.new()
	var box = BoxMesh.new()
	box.size = Vector3(4, 12, 80)
	blocker.mesh = box
	blocker.material_override = presentation.caster_material
	blocker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	blocker.position = Vector3(100, 6, 220 * FoliageChunkBuilder.GROUND_SCALE)
	holder.add_child(blocker)
	renderer.sun_slope = Vector2(-0.9, 0)
	blade.visible = false
	var bare = await capture(0, 1)
	check(bare.get_pixel(124, 236).r > 0.99, "the planted foot is inside the actual blocker shadow")
	blade.visible = true
	var shade = await capture(0, 1)
	var heights = await capture(0, 2)
	var lit_tips = 0
	var shaded_bases = 0
	for y in range(228, 237):
		for x in range(120, 129):
			var height = heights.get_pixel(x, y)
			if height.b < 0.99 or height.g > 0.01:
				continue
			lit_tips += int(shade.get_pixel(x, y).r < 0.01 and height.r > 0.1)
			shaded_bases += int(shade.get_pixel(x, y).r > 0.99)
	check(lit_tips > 0 and shaded_bases > 0, "one blade receives a shaded base and sunlit raised tips instead of one root shade")
	shade.get_region(Rect2i(112, 224, 24, 20)).save_png(directory.path_join("height-shadow.png"))
	print("MEADOW_HEIGHT_RECEIVER: lit_tips=", lit_tips, "; shaded_bases=", shaded_bases)
	blade.visible = false
	blocker.visible = false
	# Short leaves share the flat ground pigment in open sunlight. Their height
	# continues to reveal tips at shadow boundaries.
	presentation.sun.shadow_enabled = false
	renderer.sun_slope = Vector2(-0.7, -0.8)
	var ground_pigments = await capture()
	blade.visible = true
	var blade_pigments = await capture()
	# Find actual blade coverage through the independent height diagnostic.
	# Matching ground pigment is allowed to produce zero visible colour delta.
	var pigment_heights = await capture(0, 2)
	var pigment_error = 0.0
	var drawn_pixels = 0
	var revealed_tips = 0
	for y in range(228, 237):
		for x in range(120, 129):
			var height = pigment_heights.get_pixel(x, y)
			if height.b < 0.99 or height.g > 0.01:
				continue
			var first = ground_pigments.get_pixel(x, y)
			var second = blade_pigments.get_pixel(x, y)
			var delta = Vector3(first.r - second.r, first.g - second.g, first.b - second.b).abs()
			pigment_error = maxf(pigment_error, maxf(delta.x, maxf(delta.y, delta.z)))
			drawn_pixels += 1
			revealed_tips += int(second.get_luminance() > first.get_luminance() + 0.01)
	check(drawn_pixels > 0 and pigment_error <= 1.01 / 255.0 and revealed_tips == 0,
		"pure sunlit leaves match the ground; raised tips remain visible at shadow boundaries")
	print("MEADOW_PIGMENT_RECEIVER: drawn_pixels=", drawn_pixels, "; max_display_error=", roundi(pigment_error * 255.0))
	renderer.foliage_lighting = false
	blade.visible = false
	var unlit_ground = await capture()
	blade.visible = true
	check(unlit_ground.get_data() == (await capture()).get_data(),
		"unlit leaf pixels exactly preserve the ground pattern rather than stamping one root colour")
	renderer.foliage_lighting = true
	blade.visible = false
	renderer.sun_slope = Vector2(-0.7, -0.8)
	renderer.wind_strength = 1.0
	presentation.sun.shadow_enabled = false
	var paint_at_rest = await capture()
	check(paint_at_rest.get_data() == (await capture(3.25)).get_data(), "wind keeps the whole tree painting still")
	presentation.sun.shadow_enabled = true
	# Hide the tree drawings to compare the production crown and trunk casters
	# through the same wind with no grass receivers in the way.
	for entry in presentation.chunks.values():
		for child in entry.node.get_children():
			if child is MultiMeshInstance3D and child.material_override is ShaderMaterial:
				var path: String = child.material_override.shader.resource_path
				if path.get_file().begins_with("lightloom_tree"):
					child.visible = false
	var flat = await capture(0, 1)
	for phase in [3.25, 5.0, 9.5, 26.0]:
		check(flat.get_data() == (await capture(phase, 1)).get_data(), "tree shadow pixels remain fixed at wind phase %s" % phase)
	renderer.procedural_grass = true
	var rest = await capture(0, 1)
	var wind = await capture(3.25, 1)
	check(changed(flat, rest, AREA) > 10, "raised native grass breaks the flat tree shadow edge")
	check(changed(rest, wind, AREA) == 0, "grass and its shadow fringe stay fixed throughout a gust")
	check(wind.get_data() == (await capture(51.25, 1)).get_data(), "grass receivers stay anchored across the weather cycle")
	# At the widest detailed level, blades approach one screen pixel. Their
	# actual raised receiving must still survive the nearest-filtered view.
	renderer.scale = Vector2.ONE * 0.5
	renderer.position = Vector2(144, 144)
	renderer._update_visible_chunks()
	renderer.procedural_grass = false
	var low_flat = await capture(0, 1)
	renderer.procedural_grass = true
	var low_grass = await capture(0, 1)
	var low_fringe = changed(low_flat, low_grass, Rect2i(208, 208, 96, 96))
	check(not renderer.overview_active and low_fringe > 0, "actual grass shadow receiving remains visible at 0.5x zoom")
	print("MEADOW_LOW_ZOOM_FRINGE: zoom=0.5; pixels=", low_fringe)
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	renderer._update_visible_chunks()
	flat.get_region(AREA).save_png(directory.path_join("flat-shadow.png"))
	rest.get_region(AREA).save_png(directory.path_join("grass-shadow.png"))
	wind.get_region(AREA).save_png(directory.path_join("grass-shadow-wind.png"))
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var saved = world.snapshot()
	var signatures = {}
	for elevation in [25.0, 55.0, 80.0]:
		for azimuth in range(8):
			var direction = Vector2.from_angle(azimuth * TAU / 8.0)
			renderer.sun_slope = Vector2(direction.x, direction.y / FoliageChunkBuilder.GROUND_SCALE) / tan(deg_to_rad(elevation))
			var frame = await capture(0, 1)
			signatures[hash(frame.get_region(AREA).get_data())] = true
	check(signatures.size() >= 20, "height-aware grass receiving responds around the complete sun orbit")
	renderer.procedural_grass = false
	renderer.sun_slope = Vector2(-0.9, 0)
	var left = await capture()
	renderer.sun_slope = Vector2(0.9, 0)
	check(left.get_data() != (await capture()).get_data(), "actual tree shadows on the meadow respond to opposite sunlight directions")
	renderer.foliage_lighting = false
	var flat_right = await capture()
	renderer.sun_slope = Vector2(-0.9, 0)
	check(flat_right.get_data() == (await capture()).get_data(), "disabling lighting restores intrinsic meadow pigments")
	check(renderer.meshes_built == builds and get_node_count() == nodes and world.snapshot() == saved, "sun and wind allocate no grass nodes, rebuild no chunks and mutate no cells")
	print("MEADOW_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; sun_poses=", signatures.size(), "; fringe_pixels=", changed(flat, rest, AREA), "; moving_fringe=", changed(rest, wind, AREA))
	quit(0 if failures == 0 else 1)
