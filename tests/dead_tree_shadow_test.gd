extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("DEAD_TREE_SHADOW: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "chunk work settles")

func capture(time: float, debug: int = 0) -> Image:
	renderer.set_animation_time(time)
	renderer._set_environment_parameter("environment_debug", debug)
	await process_frame
	RenderingServer.force_draw(false)
	var result = viewport.get_texture().get_image()
	result.convert(Image.FORMAT_RGBA8)
	return result

func foreground_visible(value: bool) -> void:
	for entry in renderer._foliage_pass.chunks.values():
		entry.plants.visible = value

func coverage(image: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(image.get_pixel(x, y).r > 0.99)
	return count

func sample_at(cell: Vector2i) -> Rect2i:
	return Rect2i(cell * 8 + Vector2i(8, 8), Vector2i(48, 48))

func connected_shadow_reach(image: Image, foot: Vector2i, rect: Rect2i) -> float:
	var pending: Array[Vector2i] = []
	for y in range(foot.y - 1, foot.y + 1):
		for x in range(foot.x - 1, foot.x + 1):
			pending.append(Vector2i(x, y))
	var visited = {}
	var reach = 0.0
	while not pending.is_empty():
		var pixel: Vector2i = pending.pop_back()
		if visited.has(pixel) or not rect.has_point(pixel):
			continue
		visited[pixel] = true
		if image.get_pixelv(pixel).r < 0.99:
			continue
		reach = maxf(reach, Vector2(pixel - foot).length())
		for y in range(-1, 2):
			for x in range(-1, 2):
				if x != 0 or y != 0:
					pending.append(pixel + Vector2i(x, y))
	return reach

# Receiver-only contact checks catch detached shadows hidden by sprite pixels.
func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	if DisplayServer.get_name() == "headless":
		push_error("Dead-tree contact checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://dead-tree-shadows"
	DirAccess.make_dir_recursive_absolute(directory)
	var registry = ContentRegistry.new()
	check(registry.register_tile("fixture", {"id": "fixture:dead_tree", "layer": 5, "visual": {"base": "core:dead_tree"}, "rendering": {"shadow_height": 9}}) == OK, "mod dead trees inherit contact at a different height")
	check(registry.register_tile("fixture", {"id": "fixture:quiet_tree", "layer": 5, "visual": {"base": "core:dead_tree"}, "rendering": {"shadow_shape": "none"}}) == OK, "mods can disable dead-tree shadows")
	check(registry.freeze([], {}) == OK, "registry frozen")
	var world = WorldData.new(64, 29, registry)
	world.notifications_enabled = false
	for y in range(4, 60):
		for x in range(4, 60):
			world.set_cell(x, y, 0, WorldTypes.Tile.MUD if x >= 32 else WorldTypes.Tile.LAND)
	for y in range(15, 29):
		for x in range(15, 29):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	var sites = [["floor", Vector2i(22, 22), WorldTypes.Tile.DEAD_TREE],
		["mud-seam", Vector2i(32, 32), WorldTypes.Tile.DEAD_TREE],
		["grass", Vector2i(14, 44), WorldTypes.Tile.DEAD_TREE],
		["mod-mud", Vector2i(46, 18), registry.resolve("fixture:dead_tree")]]
	for site in sites:
		world.set_cell(site[1].x, site[1].y, WorldTypes.Layer.PLANT, site[2])
	var quiet = Vector2i(46, 46)
	world.set_cell(quiet.x, quiet.y, WorldTypes.Layer.PLANT, registry.resolve("fixture:quiet_tree"))
	world.notifications_enabled = true
	var saved = world.snapshot()
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.position = Vector2(16, 16)
	renderer.cloud_shadows = false
	renderer.procedural_grass = false
	viewport.add_child(renderer)
	renderer.bind_world(world)
	await settle()
	var nodes = get_node_count()
	var builds = renderer.meshes_built
	foreground_visible(false)
	for slope in [Vector2(-0.7, -0.8), Vector2(-0.85, 0), Vector2(0.7, 0.8)]:
		renderer.sun_slope = slope
		var shadow = await capture(0.0, 1)
		shadow.save_png(directory.path_join("coverage-%s.png" % str(slope.x)))
		for site in sites:
			var foot: Vector2i = site[1] * 8 + Vector2i(20, 23)
			var contact = Rect2i(foot - Vector2i.ONE, Vector2i(2, 2))
			var pixels = coverage(shadow, contact)
			var reach = connected_shadow_reach(shadow, foot, sample_at(site[1]))
			print("DEAD_TREE_CONTACT surface=", site[0], " sun=", slope, " foot_pixels=", pixels, " reach=", reach)
			check(pixels > 0 and reach > 4.0, "dead-tree shadow connects its opaque foot to branches on " + site[0])
		check(coverage(shadow, sample_at(quiet)) == 0, "disabled profile adds no root shadow")
		renderer._foliage_pass.sun.shadow_enabled = false
		var clear = await capture(0.0, 1)
		for site in sites:
			check(coverage(clear, sample_at(site[1])) == 0, "contact comes exclusively from the real shadow map")
		renderer._foliage_pass.sun.shadow_enabled = true
		check(shadow.get_data() == (await capture(5.0, 1)).get_data(), "dead-tree contact is stable during wind")
	check(saved == world.snapshot() and nodes == get_node_count() and builds == renderer.meshes_built, "contact changes no simulation data, nodes or chunk builds")
	foreground_visible(true)
	renderer.sun_slope = Vector2(-0.7, -0.8)
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272, 272) - Vector2(260, 260) * zoom + Vector2(0.3, 0.7)
		await settle()
		var first = await capture(0.0)
		renderer.refresh()
		await settle()
		check(first.get_data() == (await capture(0.0)).get_data(), "dead-tree shadows retain exact contact after fractional-zoom rebuilds")
	renderer.scale = Vector2.ONE * 8.0
	for site in sites:
		var focus: Vector2 = Vector2(site[1] * 8 + Vector2i(4, 7))
		renderer.position = Vector2(viewport.size) * 0.5 - focus * 8.0
		await settle()
		(await capture(0.0)).save_png(directory.path_join("contact-" + site[0] + ".png"))
	print("DEAD_TREE_SHADOW_RESULT: ", "PASS" if failures == 0 else "FAIL", "; ", directory)
	quit(0 if failures == 0 else 1)
