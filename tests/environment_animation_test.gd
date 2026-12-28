extends SceneTree
const NativeCapture = preload("res://tests/support/native_capture.gd")
const RenderFixture = preload("res://tests/support/render_fixture.gd")

const TREE_SITES = [Vector2i(31, 32), Vector2i(36, 32), Vector2i(31, 37), Vector2i(27, 27)]
const BUSH_SITE = Vector2i(36, 37)
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("ENVIRONMENT: " + message)

func _draw() -> void:
	# Reflections, the 3D pass and its containing viewport draw in order.
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)

func _settle() -> void:
	check(await NativeCapture.settle(self, renderer), "native fixture and requested camera settle")

func _run() -> void:
	_check_art()
	if DisplayServer.get_name() == "headless":
		push_error("Environment animation checks require a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://animation-pixels"
	check(DirAccess.make_dir_recursive_absolute(directory) == OK, "capture directory created")
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.bushes_visible = true
	renderer.cloud_shadows = false
	renderer.foliage_lighting = false
	renderer.position = Vector2(16, 16)
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	var world = _fixture()
	var saved = world.snapshot()
	renderer.environmental_animation = false
	renderer.water_effects = false
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	await _settle()
	# Identify water from the preserved atlas, independently of the new palette.
	var authored = viewport.get_texture().get_image()
	var water_pixels = {}
	for y in range(544):
		for x in range(544):
			if authored.get_pixel(x, y) == renderer._visuals.water_color:
				water_pixels[Vector2i(x, y)] = true
	renderer.water_effects = true
	await _draw()
	var still = viewport.get_texture().get_image()
	still.convert(Image.FORMAT_RGBA8)
	# Neighboring 3D clumps may overlap soil pixels.
	# Hide only that foreground while checking fixed sprite roots and row caps.
	renderer.procedural_grass = false
	await _draw()
	var fixed_reference = viewport.get_texture().get_image()
	renderer.procedural_grass = true
	var grass_pixels = _grass_pixels(world)
	var plant_regions: Array[Rect2i] = [Rect2i(23 * 8, 39 * 8, 20 * 8, 6 * 8), Rect2i(BUSH_SITE * 8 - Vector2i(6, 12), Vector2i(20, 22))]
	for cell in TREE_SITES:
		plant_regions.append(Rect2i(cell * 8 + Vector2i(-32, -64), Vector2i(72, 80)))
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var trunk_buffers: Array[Dictionary] = []
	for entry in renderer._foliage_pass.chunks.values():
		for child in entry.node.get_children():
			if child is MultiMeshInstance3D and child.material_override is ShaderMaterial and child.material_override.shader.resource_path.ends_with("lightloom_tree.gdshader"):
				trunk_buffers.append({"mesh": child.multimesh, "buffer": child.multimesh.buffer})
	var meshes = {}
	for coords in renderer._cache:
		meshes[coords] = [renderer._foliage_pass.chunks[coords].node.get_child(0).mesh, renderer._foliage_pass.chunks[coords].plants.mesh]
	renderer.environmental_animation = true
	var changed_water = 0
	var changed_plants = 0
	var changed_grass = 0
	var loop_start = PackedByteArray()
	for time in [0.0, 0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.5, 3.5, 4.5, 5.25]:
		renderer.set_animation_time(time)
		await _draw()
		var image = viewport.get_texture().get_image()
		image.convert(Image.FORMAT_RGBA8)
		if time == 0.0:
			loop_start = image.get_data()
		for y in range(544):
			for x in range(544):
				var point = Vector2i(x, y)
				if image.get_pixelv(point) == still.get_pixelv(point):
					continue
				var pixel = point - Vector2i(16, 16)
				if Rect2i(0, 0, 512, 512).has_point(pixel):
					if water_pixels.has(point):
						changed_water += 1
					elif plant_regions.any(func(rect): return rect.has_point(pixel)):
						changed_plants += 1
					elif not grass_pixels.has(pixel):
						check(false, "motion never alters bare land, bank silhouettes, stone structures or roads")
				else:
					check(water_pixels.has(point), "only the ocean backdrop animates outside the island grid")
		renderer.procedural_grass = false
		await _draw()
		var fixed_bases = viewport.get_texture().get_image()
		renderer.procedural_grass = true
		# Check instance ownership independently of the isolated drawing below.
		for trunk in trunk_buffers:
			check(trunk.mesh.buffer == trunk.buffer, "tree roots and instance transforms remain fixed across both chunk seams")
		# Soil rows retain their exact appearance below animated crop tips.
		for y in [40, 43]:
			for x in range(24, 42):
				for row in range(5, 8):
					for column in range(8):
						var point = Vector2i(x * 8 + column + 16, y * 8 + row + 16)
						check(fixed_bases.get_pixelv(point) == fixed_reference.get_pixelv(point), "soil, crop roots and row caps do not move")
		if time == 0.5:
			image.save_png(directory.path_join("animated-fixture.png"))
	check(changed_water > 100 and changed_plants == 0, "water moves without disturbing shrubs, crop tips or their shadows")
	check(renderer.meshes_built == builds and get_node_count() == nodes, "animation never rebuilds meshes or adds per-plant nodes")
	for coords in meshes:
		check(meshes[coords] == [renderer._foliage_pass.chunks[coords].node.get_child(0).mesh, renderer._foliage_pass.chunks[coords].plants.mesh], "GPU playback retains the same chunk meshes")
	check(world.snapshot() == saved, "animation changes no world, save or network data")
	renderer.set_animation_time(16.0)
	await _draw()
	var short_loop = viewport.get_texture().get_image()
	var loop_image = Image.create_from_data(544, 544, false, Image.FORMAT_RGBA8, loop_start)
	var water_changes = 0
	for y in range(544):
		for x in range(544):
			var point = Vector2i(x, y)
			if short_loop.get_pixelv(point) != loop_image.get_pixelv(point):
				if water_pixels.has(point):
					water_changes += 1
	check(water_changes > 100, "water keeps moving at sixteen seconds")
	# The tide also washes gentle land receivers, so a flat-water colour mask
	# alone cannot identify every animated water pixel. Isolate water to check
	# the complete foliage cycle without excluding any foliage pixels.
	renderer.water_effects = false
	renderer.set_animation_time(0.0)
	await _draw()
	var dry_loop = viewport.get_texture().get_image().get_data()
	renderer.set_animation_time(48.0)
	await _draw()
	check(dry_loop == viewport.get_texture().get_image().get_data(),
		"wild and cultivated foliage stay planted over the full clock")
	# Check shaded and sunlit grass on opposite sides of a chunk boundary.
	renderer.foliage_lighting = true
	var clearing = Rect2i(170, 229, 160, 86)
	renderer.environmental_animation = false
	await _draw()
	var resting = viewport.get_texture().get_image()
	renderer.environmental_animation = true
	for t in [3.25, 7.5, 8.5]:
		renderer.set_animation_time(t)
		await _draw()
		var current = viewport.get_texture().get_image()
		var at_rest = current.get_region(clearing).get_data() == resting.get_region(clearing).get_data()
		if t == 3.25:
			for pixel: Vector2i in grass_pixels:
				var point = pixel + Vector2i(16,16)
				if not Rect2i(Vector2i.ZERO, viewport.size).has_point(point): continue
				if current.get_pixelv(point) == resting.get_pixelv(point): continue
				if not plant_regions.any(func(rect): return rect.has_point(pixel)):
					changed_grass += 1
		check(at_rest, "sunlit and shaded grass stays fixed at " + str(t))
	check(changed_grass == 0, "gusts never move grass or its raised receivers")
	renderer.foliage_lighting = false
	renderer.water_effects = true
	# Crop and water material periods are checked independently. Replaying a
	# fixed scene clock must restore the scene even when their periods differ.
	renderer.set_animation_time(0.0)
	await _draw()
	var replay = viewport.get_texture().get_image()
	replay.convert(Image.FORMAT_RGBA8)
	check(loop_start == replay.get_data(), "replaying the initial clock restores the complete animated scene")
	renderer.set_animation_time(1.25)
	await _draw()
	var before = viewport.get_texture().get_image().get_data()
	renderer.refresh()
	await _settle()
	check(before == viewport.get_texture().get_image().get_data(), "rebuilding animated chunks retains exact world-space phase and seam pixels")
	for zoom in [1.3, 2.4, 3.7]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(viewport.size) * 0.5 - Vector2(256, 256) * zoom + Vector2(0.3, 0.7)
		await _settle()
		before = viewport.get_texture().get_image().get_data()
		renderer.refresh()
		await _settle()
		check(before == viewport.get_texture().get_image().get_data(), "clipped foliage and shoreline poses retain phase at fractional zoom " + str(zoom))
	renderer.scale = Vector2.ONE
	renderer.position = Vector2(16, 16)
	renderer.environmental_animation = false
	await _settle()
	var frozen = viewport.get_texture().get_image().get_data()
	renderer.set_animation_time(37.125)
	await _draw()
	check(frozen == viewport.get_texture().get_image().get_data(), "disabled motion preserves every pixel across clock changes")
	await _check_static_tree(world, saved)
	print("ENVIRONMENT_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); water changes=", changed_water, " foliage changes=", changed_plants, " grass changes=", changed_grass)
	quit(0 if failures == 0 else 1)

func _check_static_tree(world: WorldData, saved: Dictionary) -> void:
	renderer.environmental_animation = true
	renderer.procedural_grass = false
	renderer.water_effects = false
	renderer._foliage_pass.sun.shadow_enabled = false
	var builds = renderer.meshes_built
	var site: Vector2i = TREE_SITES.back()
	var foot = Vector2i(16,16) + site * 8 + Vector2i(4,8)
	var trunk_area = Rect2i(foot - Vector2i(2,2), Vector2i(4,2))
	var crown_area = Rect2i(foot - Vector2i(18,28), Vector2i(36,23))
	renderer.set_animation_time(0.0)
	await _draw()
	var rest = viewport.get_texture().get_image()
	var crown = rest.get_region(crown_area).get_data()
	var trunk = rest.get_region(trunk_area).get_data()
	for sample in range(1, 49):
		renderer.set_animation_time(float(sample))
		await _draw()
		var frame = viewport.get_texture().get_image()
		check(frame.get_region(crown_area).get_data() == crown, "wind leaves the crown unchanged at %ds" % sample)
		check(frame.get_region(trunk_area).get_data() == trunk, "wind leaves the trunk unchanged at %ds" % sample)
	check(renderer.meshes_built == builds and world.snapshot() == saved, "wind keeps every world cell and chunk mesh")

func _grass_pixels(_world: WorldData) -> Dictionary:
	# Cover the production clumps, including raised blades beyond their root cells.
	var mask = {}
	for coords in renderer.active_chunks:
		var instances: MultiMesh = renderer._foliage_pass.chunks[coords].grass.multimesh
		for index in range(instances.instance_count):
			var transform = instances.get_instance_transform(index)
			var root = Vector2(coords * 256) + Vector2(transform.origin.x, transform.origin.z / FoliageChunkBuilder.GROUND_SCALE)
			var height = ceili(transform.basis.y.length() / FoliageChunkBuilder.HEIGHT_SCALE) + 2
			var half_width = ceili(transform.basis.x.length() * 0.5) + 2
			for y in range(floori(root.y) - height, ceili(root.y) + 3):
				for x in range(floori(root.x) - half_width, ceili(root.x) + half_width + 1):
					mask[Vector2i(x, y)] = true
	return mask

func _fixture() -> WorldData:
	var world = WorldData.new(64, 1)
	world.notifications_enabled = false
	for y in range(8, 56):
		for x in range(8, 56):
			world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
	for y in range(10, 26):
		for x in range(28, 35):
			world.set_cell(x, y, 0, WorldTypes.Tile.WATER)
	for cell in TREE_SITES:
		world.set_cell(cell.x, cell.y, 5, WorldTypes.Tile.TREE)
	world.set_cell(BUSH_SITE.x, BUSH_SITE.y, 5, WorldTypes.Tile.BUSH)
	for y in [40, 43]:
		for x in range(24, 42):
			world.set_cell(x, y, 2, WorldTypes.Tile.TILLED_SOIL)
			if x != 32:
				world.set_cell(x, y, 5, WorldTypes.Tile.YOUNG_CROPS if y == 40 else WorldTypes.Tile.RIPE_CROPS)
	for x in range(14, 51):
		world.set_cell(x, 49, 1, WorldTypes.Tile.STONE_ROAD)
	world.set_cell(42, 33, 2, WorldTypes.Tile.CLEAN_FLOOR)
	return world

func _check_art() -> void:
	var visuals = TileVisuals.new()
	check(not visuals.mesh_preset(WorldTypes.Tile.TREE).is_empty() and not visuals.plant_regions.has(WorldTypes.Tile.TREE), "living trees use their fitted paint exclusively")
	var atlas: Image = visuals.texture.get_image()
	var side = WorldTypes.CELL_PIXELS
	for stage in [1, 2]:
		var name = "young" if stage == 1 else "ripe"
		var sheet: Image = load("res://asset/animations/" + name + "-crops-wind.png").get_image()
		var stride = sheet.get_width() / 4
		check(sheet.get_height() >= side, "crop sheet contains a full resting pose")
		for section in range(4):
			var animated = visuals.animation_region(visuals._farm_lookup[stage][section])
			var origin = Vector2i(animated.region.position)
			var pose = sheet.get_region(Rect2i(section * stride, 0, stride, side))
			check(animated.region.size.y == side and atlas.get_region(Rect2i(origin, pose.get_size())).get_data() == pose.get_data(), "crop art uses its exact planted pose")
