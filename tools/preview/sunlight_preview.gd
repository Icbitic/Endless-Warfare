extends SceneTree

# Capture a complete sun orbit through the production renderer. Mesh geometry
# and camera stay fixed so surface lighting and cast shadows are readable.
# Usage: Godot --path . --script tools/preview/sunlight_preview.gd -- <directory> [--stills]
# --stills captures eight azimuths at each elevation without producing a video.
const FPS = 20
const DURATION = 12
const ZOOM = 3.0
const START_AZIMUTH = 225.0
const ELEVATIONS = [55.0, 25.0, 75.0]
const COMPASS_CENTER = Vector2(1180, 717)
const DIRECTIONS = ["east", "southeast", "south", "southwest", "west", "northwest", "north", "northeast"]
var renderer: WorldRenderer
var heading: Label
var sun_ray: Line2D
var sun_marker: ColorRect
var sites: Array[Vector2i] = []
var shapes: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _label(parent: Node, position: Vector2, text: String, size: int = 18) -> Label:
	var label = Label.new()
	label.position = position
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color("e3e9d4"))
	parent.add_child(label)
	return label

func _world() -> WorldData:
	var world = WorldData.new(64, 29)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	var visuals = TileVisuals.new()
	var preset: Dictionary = visuals.mesh_objects.presets[visuals.mesh_preset(WorldTypes.Tile.TREE)]
	for variant in preset.variants:
		shapes.append(variant.name)
	for variant in range(shapes.size()):
		var site = Vector2i(-1, -1)
		for dy in [0, -1, 1, -2, 2, -3, 3, -4, 4]:
			for dx in [0, -1, 1, -2, 2, -3, 3, -4, 4]:
				var candidate = Vector2i(12 + variant * 13 + dx, 32 + dy)
				if MeshObjectBuilder.variant_for(preset, candidate, world.world_seed).art == preset.variants[variant].art:
					site = candidate
					break
			if site.x >= 0:
				break
		assert(site.x >= 0, "Every source tree shape must appear in the review")
		sites.append(site)
		world.set_cell(site.x, site.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	world.notifications_enabled = true
	return world

func _compass(parent: Node) -> void:
	var center = COMPASS_CENTER
	var ring = Line2D.new()
	ring.width = 1.0
	ring.default_color = Color("6c817b")
	for step in range(33):
		ring.add_point(center + Vector2.from_angle(step * TAU / 32.0) * 22.0)
	parent.add_child(ring)
	sun_ray = Line2D.new()
	sun_ray.width = 2.0
	sun_ray.default_color = Color("e6c978")
	sun_ray.add_point(center)
	sun_ray.add_point(center)
	parent.add_child(sun_ray)
	sun_marker = ColorRect.new()
	sun_marker.color = Color("e6c978")
	sun_marker.size = Vector2.ONE * 8.0
	parent.add_child(sun_marker)
	_label(parent, center + Vector2(-5, -44), "N", 13)
	_label(parent, center + Vector2(31, -10), "E", 13)
	_label(parent, center + Vector2(-5, 25), "S", 13)
	_label(parent, center + Vector2(-43, -10), "W", 13)

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Sunlight preview requires a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://sunlight-preview"
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		quit(1)
		return
	var canvas = SubViewport.new()
	canvas.size = Vector2i(1280, 768)
	canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(canvas)
	var background = ColorRect.new()
	background.size = Vector2(canvas.size)
	background.color = Color("19282e")
	canvas.add_child(background)
	_label(canvas, Vector2(24, 16), "Rotating sunlight · 360°", 26)
	_label(canvas, Vector2(740, 24), "Production renderer · fixed camera · 3× native pixels", 17)
	var view = SubViewport.new()
	view.size = Vector2i(1232, 608)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.scale = Vector2.ONE * ZOOM
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	renderer.procedural_grass = true
	renderer.water_effects = false
	renderer.water_reflections = false
	renderer.wind_strength = 0.0
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var world = _world()
	# Centre the fixed camera on the roots, leaving room on every side for the
	# complete low-elevation shadows throughout the orbit.
	var focus = Vector2(sites[0] + sites[-1]) * WorldTypes.CELL_SIZE * 0.5 + Vector2(4, 8)
	renderer.position = Vector2(view.size) * 0.5 - focus * ZOOM
	renderer.bind_world(world)
	var scene = TextureRect.new()
	scene.position = Vector2(24, 68)
	scene.size = Vector2(view.size)
	scene.texture = view.get_texture()
	scene.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	canvas.add_child(scene)
	for variant in range(sites.size()):
		_label(canvas, Vector2(24 + renderer.position.x + (sites[variant].x * 8 + 4) * ZOOM - 72, 682), shapes[variant], 16)
	heading = _label(canvas, Vector2(24, 718), "", 18)
	_label(canvas, Vector2(650, 721), "Wind and clouds paused", 16)
	_compass(canvas)
	var display = TextureRect.new()
	display.texture = canvas.get_texture()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	root.add_child(display)
	var deadline = Time.get_ticks_msec() + 15000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not renderer.is_idle():
		push_error("Sunlight preview chunks did not settle")
		quit(1)
		return
	var meshes = renderer.meshes_built
	var nodes = get_node_count()
	var stills = args.has("--stills")
	var orbit_frames = 8 if stills else FPS * DURATION
	var frames = orbit_frames * ELEVATIONS.size()
	var signatures: Dictionary = {}
	for frame in range(frames):
		var elevation: float = ELEVATIONS[frame / orbit_frames]
		var sun_radius = 1.0 / tan(deg_to_rad(elevation))
		var azimuth = fposmod(START_AZIMUTH + (frame % orbit_frames) * 360.0 / orbit_frames, 360.0)
		var direction = Vector2.from_angle(deg_to_rad(azimuth))
		# Cancel the map's foreshortening so this is a circular world-space orbit
		# at a constant physical elevation, rather than an elliptical light path.
		renderer.sun_slope = Vector2(direction.x, direction.y / FoliageChunkBuilder.GROUND_SCALE) * sun_radius
		heading.text = "Sun from %s · azimuth %03d° · elevation %d°" % [DIRECTIONS[roundi(azimuth / 45.0) % 8], roundi(azimuth) % 360, roundi(elevation)]
		var sun_position = COMPASS_CENTER + direction * 22.0
		sun_ray.set_point_position(1, sun_position)
		sun_marker.position = sun_position - sun_marker.size * 0.5
		# The production 3D pass and its containing 2D viewport draw in order.
		for pass_index in range(3):
			await process_frame
			RenderingServer.force_draw(false)
		var image = canvas.get_texture().get_image()
		if image.save_png(directory.path_join("frame-%04d.png" % frame)) != OK:
			push_error("Could not save sunlight preview frame")
			quit(1)
			return
		if frame % (orbit_frames / 4) == 0:
			signatures[str(frame)] = hash(view.get_texture().get_image().get_data())
	assert(renderer.meshes_built == meshes and get_node_count() == nodes, "Sun motion must not rebuild chunks or add nodes")
	var metadata = {
		"capture_mode": "stills" if stills else "animation",
		"fps": 0 if stills else FPS, "duration_seconds": 0 if stills else DURATION * ELEVATIONS.size(), "frames": frames,
		"size": [canvas.size.x, canvas.size.y], "sun_orbit_degrees": 360,
		"sun_elevation_degrees": ELEVATIONS,
		"start_azimuth_degrees": START_AZIMUTH,
		"native_pixel_zoom": ZOOM,
		"camera_focus": [focus.x, focus.y],
		"tree_sites": sites.map(func(site): return [site.x, site.y]),
		"quarter_turn_scene_hashes": signatures,
		"world_seed": world.world_seed,
		"shadows": renderer._foliage_pass.sun.shadow_enabled,
		"wind_paused": true, "clouds_paused": true,
		"mesh_count_unchanged": renderer.meshes_built == meshes,
		"node_count_unchanged": get_node_count() == nodes,
	}
	var output = FileAccess.open(directory.path_join("capture.json"), FileAccess.WRITE)
	output.store_string(JSON.stringify(metadata, "\t") + "\n")
	print("SUNLIGHT_PREVIEW_RESULT: PASS; frames=", frames, "; mode=", metadata.capture_mode, "; output=", ProjectSettings.globalize_path(directory))
	quit()
