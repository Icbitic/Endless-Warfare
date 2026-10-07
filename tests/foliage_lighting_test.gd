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
		push_error("FOLIAGE: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			RenderingServer.force_draw(false)
			return
	check(false, "streaming settles")

func capture(time: float, debug: int = 0) -> Image:
	renderer.set_animation_time(time)
	renderer._set_environment_parameter("environment_debug", debug)
	await process_frame
	RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func differences(first: Image, second: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count

func art_comparison(first: Image, second: Image, rect: Rect2i, tree_art: Image = null) -> Vector2i:
	var result = Vector2i.ZERO # Unexpected changes / authored alpha rounding.
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var a = first.get_pixel(x, y)
			var b = second.get_pixel(x, y)
			if a == b:
				continue
			var opacity = tree_art.get_pixel((x - rect.position.x) % 8 + 1, y - rect.position.y).a if tree_art else 1.0
			# As with the atlas fence tests, only original translucent texels can
			# differ by one byte between CanvasItem and spatial alpha blending.
			var rounding = opacity > 0.0 and opacity < 1.0 and a.a == b.a
			for channel in range(3):
				rounding = rounding and absi(roundi(a[channel] * 255) - roundi(b[channel] * 255)) <= 1
			if rounding:
				result.y += 1
			else:
				result.x += 1
	return result

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://foliage-pixels"
	DirAccess.make_dir_recursive_absolute(directory)
	var registry = ContentRegistry.new()
	check(registry.patch_tile("fixture", "core:black_wall", {"rendering": {"shadow_height": 3}}) == OK, "content mods can set caster height")
	check(registry.register_tile("fixture", {"id": "fixture:bad", "layer": 0, "visual": {"base": "core:land"}, "rendering": {"grass_density": 4}}) == ERR_INVALID_DATA, "unbounded grass density is rejected")
	check(registry.freeze([], {}) == OK, "rendering metadata freezes")
	var world = WorldData.new(64, 29, registry)
	world.notifications_enabled = false
	for y in range(5, 59):
		for x in range(5, 59):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
	for x in range(12, 26):
		world.set_cell(x, 19, WorldTypes.Layer.WALL, WorldTypes.Tile.BLACK_WALL)
	for y in range(10, 50):
		world.set_cell(10, y, WorldTypes.Layer.WALL, WorldTypes.Tile.BLACK_WALL)
	for y in range(26, 38):
		for x in range(28, 36):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	for pos in [Vector2i(31, 25), Vector2i(32, 25), Vector2i(29, 31), Vector2i(31, 32), Vector2i(40, 40)]:
		world.set_cell(pos.x, pos.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	for x in range(16, 45):
		world.set_cell(x, 53, WorldTypes.Layer.PATH, WorldTypes.Tile.DIRT_ROAD)
	for y in range(42, 49):
		for x in range(45, 52):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER)
	for x in range(44, 53):
		world.set_cell(x, 44, WorldTypes.Layer.PATH, WorldTypes.Tile.BRIDGE)
	world.notifications_enabled = true
	var saved = world.snapshot()
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false # Isolate the 16-second foliage loop.
	renderer.position = Vector2(16, 16)
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	await settle()
	var nodes = get_node_count()
	var builds = renderer.meshes_built
	var first = await capture(0.0)
	first.save_png(directory.path_join("foliage-rest.png"))
	var second = await capture(5.0)
	second.save_png(directory.path_join("foliage-wind.png"))
	check(differences(first, second, Rect2i(56, 56, 400, 400)) > 500, "wind changes visible blades and crown lighting")
	# This patch is below every tree sprite, so changes can only be cast shadows.
	check(differences(first, second, Rect2i(32 * 8 + 16, 34 * 8 + 16, 16, 16)) > 0, "swaying crowns change shadows on clean floors away from sprite pixels")
	check(world.snapshot() == saved and renderer.meshes_built == builds and get_node_count() == nodes, "wind changes no simulation data, mesh builds or node count")
	check(first.get_data() == (await capture(16.0)).get_data(), "wind, shadows and water share an exact repeatable loop")
	renderer.set_foliage_interactors([Vector4(160, 280, 24, 1)])
	check(differences(first, await capture(0.0), Rect2i(140, 260, 56, 56)) > 20, "presentation interactors bend grass locally without adding pawn state")
	check(world.snapshot() == saved and renderer.meshes_built == builds, "grass interaction does not mutate the simulation or rebuild chunks")
	renderer.set_foliage_interactors([])
	check(first.get_data() == (await capture(0.0)).get_data(), "grass recovers exactly after an interactor is removed")
	var before = await capture(3.5)
	renderer.refresh()
	await settle()
	check(before.get_data() == (await capture(3.5)).get_data(), "grass, wind and shadows survive chunk rebuilds without seams")
	# Pixels on tall grass can be lit above a low wall's ground shadow. Inspect
	# independently rendered height and coverage views, rather than comparing
	# the shader with another copy of its implementation.
	renderer.wind_strength = 0.0
	renderer.sun_slope = Vector2(-0.9, 0.0)
	renderer.procedural_grass = false
	var ground_shadow = await capture(0.0, 1)
	renderer.procedural_grass = true
	var blade_shadow = await capture(0.0, 1)
	var heights = await capture(0.0, 2)
	ground_shadow.save_png(directory.path_join("ground-shadow.png"))
	blade_shadow.save_png(directory.path_join("blade-shadow.png"))
	heights.save_png(directory.path_join("blade-heights.png"))
	var lifted = 0
	var shaded = 0
	for y in range(10 * 8 + 16, 49 * 8 + 16):
		for x in range(11 * 8 + 16, 13 * 8 + 16):
			var color = heights.get_pixel(x, y)
			if color.b < 0.99 or color.g > 0.01:
				continue
			var height = roundi(color.r * 16.0)
			if height >= 3 and ground_shadow.get_pixel(x, y + height).r > 0.99 and blade_shadow.get_pixel(x, y).r < 0.01:
				lifted += 1
			if blade_shadow.get_pixel(x, y).r > 0.99:
				shaded += 1
	check(lifted > 5 and shaded > 5, "blades receive shadows at their own height, with lit tips above shaded ground")
	# Check actual instance roots, including chunks on either side of a seam.
	for coords in renderer._foliage_pass.chunks:
		var multimesh: MultiMesh = renderer._foliage_pass.chunks[coords].grass.multimesh
		for i in range(multimesh.instance_count):
			var point = multimesh.get_instance_transform(i).origin
			var cell = coords * 32 + Vector2i(floori(point.x / 8), floori(point.z / FoliageChunkBuilder.GROUND_SCALE / 8))
			check(world.get_cell(cell.x, cell.y, 0) == WorldTypes.Tile.LAND and world.get_cell(cell.x, cell.y, 1) < 0 and world.get_cell(cell.x, cell.y, 2) < 0 and world.get_cell(cell.x, cell.y, 4) < 0, "grass roots stay off water, paths, floors and walls")
	var old_shadow = await capture(0.0, 1)
	world.set_cell(31, 29, WorldTypes.Layer.WALL, WorldTypes.Tile.BLACK_WALL)
	await settle()
	check(differences(old_shadow, await capture(0.0, 1), Rect2i(32 * 8 + 16, 28 * 8 + 16, 16, 24)) > 0, "a caster edit updates shadows across a chunk seam without rebuilding receiver meshes")
	renderer.wind_strength = 1.0
	renderer.sun_slope = Vector2(-0.7, -0.8)
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(272, 272) - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
		await settle()
		before = await capture(4.0)
		renderer.refresh()
		await settle()
		check(before.get_data() == (await capture(4.0)).get_data(), "fractional zoom does not change blade positions or split shadows")
	# The new terrain pass must preserve ordinary art and raised overlays.
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	renderer.procedural_grass = false
	renderer.foliage_lighting = false
	renderer.environmental_animation = false
	await settle()
	var spatial_art = await capture(0.0)
	spatial_art.save_png(directory.path_join("spatial-art.png"))
	renderer.volumetric_foliage = false
	await settle()
	var atlas_art = await capture(0.0)
	atlas_art.save_png(directory.path_join("atlas-art.png"))
	var tree_art: Image = load("res://asset/animations/tree-wind.png").get_image()
	var samples = [Rect2i(352, 32, 16, 16), Rect2i(288, 296, 8, 8), Rect2i(400, 368, 8, 16), Rect2i(224, 440, 16, 8), Rect2i(264, 208, 16, 16), Rect2i(336, 328, 8, 16)]
	for i in range(samples.size()):
		var result = art_comparison(spatial_art, atlas_art, samples[i], tree_art if i >= 4 else null)
		print("FOLIAGE_ART ", samples[i], " changed=", result.x, " alpha_rounding=", result.y)
		check(result.x == 0, "3D receivers preserve original water, floors, bridges, paths and tree texels")
	print("FOLIAGE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; lifted tips=", lifted, "; shaded blades=", shaded, "; ", directory)
	quit(0 if failures == 0 else 1)
