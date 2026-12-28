extends SceneTree
const RenderFixture = preload("res://tests/support/render_fixture.gd")
const NativeCapture = preload("res://tests/support/native_capture.gd")

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("OBJECT_SHADOW: " + message)

func settle() -> void:
	check(await NativeCapture.settle(self, renderer), "native fixture and requested camera settle")

func capture(time: float, debug: int = 0) -> Image:
	renderer.set_animation_time(time)
	renderer.set_presentation_parameter("environment_debug", debug)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var result = viewport.get_texture().get_image()
	result.convert(Image.FORMAT_RGBA8)
	return result

func check_caster_faces(shadow: Image, projection := Vector2i.ZERO) -> void:
	var sun_facing = {}
	var wood = {}
	var foliage = renderer._foliage_pass
	for index in foliage._shadow_views:
		var caster: MultiMeshInstance3D = foliage._shadow_views[index]
		if not caster.visible: continue
		var batch = caster.multimesh
		var part = foliage.mesh_objects.batches[index]
		if caster.material_override == foliage.mesh_objects.prop_batch.shadow_material:
			check(part.role == "trunk_shadow", "near crowns keep their sculpted contours")
			wood[caster] = [batch.mesh, part]
			continue
		var closed_mesh = part.mesh
		if batch.mesh != closed_mesh:
			sun_facing[batch] = batch.mesh
			batch.mesh = closed_mesh
	var closed = await capture(0.0, 1)
	for batch: MultiMesh in sun_facing:
		batch.mesh = sun_facing[batch]
	check(not sun_facing.is_empty() and closed.get_data() == shadow.get_data(),
		"the sun-facing meshes cast the same native shadow as the closed volumes")
	if not foliage.mesh_objects.prop_batch.analytic_shadows: return
	check(not wood.is_empty(), "near trunks use fitted shadow depth")
	for caster in wood:
		caster.multimesh.mesh = wood[caster][1].mesh
		caster.material_override = wood[caster][1].material
	var faceted = await capture(0.0, 1)
	for caster in wood:
		caster.multimesh.mesh = wood[caster][0]
		caster.material_override = foliage.mesh_objects.prop_batch.shadow_material
	for root in [Vector2i(38, 26), Vector2i(50, 42)]:
		var area = sample_at(root, projection)
		var delta = changed(faceted, shadow, area)
		check(delta <= coverage(faceted, area) * 0.05, "fitted wood keeps the tree silhouette, %d changed pixels at %s" % [delta, root])

func foreground_visible(value: bool) -> void:
	# Coverage captures isolate receivers from visible object pixels. Casters
	# remain in the same production scene, with their actual shader/material.
	for entry in renderer._foliage_pass.chunks.values():
		entry.plants.visible = value
		for child in entry.node.get_children():
			if not child is MultiMeshInstance3D:
				continue
			if entry.tree_paint.has(child):
				child.visible = value
				continue
			for part in renderer._visuals.mesh_objects.batches:
				if child.multimesh.mesh != part.mesh:
					continue
				child.visible = value or part.shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				child.cast_shadow = part.shadow if value else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		for child in entry.node.get_children():
			if child is MultiMeshInstance3D and child.material_override == renderer._foliage_pass.shrub_material and child.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				child.visible = value

func changed(first: Image, second: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(first.get_pixel(x, y) != second.get_pixel(x, y))
	return count

func coverage(image: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			count += int(image.get_pixel(x, y).r > 0.99)
	return count

func sample_at(cell: Vector2i, projection := Vector2i.ZERO) -> Rect2i:
	var area = Rect2i(cell * 8 + Vector2i(8, 8), Vector2i(48, 48))
	return area.merge(Rect2i(area.position + projection, area.size))

func connected_shadow_reach(image: Image, foot: Vector2i, rect: Rect2i) -> float:
	# Flood actual receiver pixels from the trunk's foot. Counting total shadow
	# area alone misses a canopy floating away from its base.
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

func check_solar_reach() -> void:
	# The shadow retains the reach of a real morning sun. Measure only the
	# silhouette that connects back to the trunk, clear of neighbouring props.
	var tree_cell = Vector2i(38, 26)
	var origin = RenderFixture.root_contact_pixel(renderer, tree_cell) + Vector2i(16,16)
	var reaches: Array[float] = []
	renderer.set_presentation_parameter("geographic_climate", true)
	for hour in [12.0, 7.25]:
		var solar = WorldGeography.solar(Vector2(WorldGeography.cell_at(0, 46)), hour / 24.0)
		renderer.set_solar_direction(solar.direction)
		await settle()
		var mask = await capture(0.0, 1)
		check(renderer._foliage_pass.sun.global_basis.z.normalized().is_equal_approx(solar.direction),
			"the caster follows the actual solar elevation and bearing")
		# Include the crown in the comparison even when it lands well beyond
		# the normal 48-pixel sample. The fixture's trees rise about 18 units.
		var projection = Vector2i(-Vector2(solar.direction.x, solar.direction.z / FoliageChunkBuilder.GROUND_SCALE) * (18.0 / solar.direction.y))
		reaches.append(connected_shadow_reach(mask, origin, sample_at(tree_cell, projection)))
		await check_caster_faces(mask, projection)
	print("OBJECT_SOLAR_REACH noon=", reaches[0], " morning=", reaches[1])
	check(reaches[0] > 4.0 and reaches[1] > 2.0 * reaches[0], "the low sun casts a full, continuous morning shadow")
	renderer.set_presentation_parameter("geographic_climate", false)

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://object-shadows"
	DirAccess.make_dir_recursive_absolute(directory)
	var registry = ContentCatalog.new()
	var world = WorldData.new(64, 29, registry)
	world.notifications_enabled = false
	for y in range(4, 60):
		for x in range(4, 60):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	var sites = [
		["fence", Vector2i(10, 10), WorldTypes.Tile.FENCE],
		["dead tree", Vector2i(24, 10), WorldTypes.Tile.DEAD_TREE],
		["young crops", Vector2i(38, 10), WorldTypes.Tile.YOUNG_CROPS],
		["ripe crops", Vector2i(10, 26), WorldTypes.Tile.RIPE_CROPS],
		["wall", Vector2i(24, 26), WorldTypes.Tile.WALL],
		["living tree", Vector2i(38, 26), WorldTypes.Tile.TREE],
		["bush", Vector2i(10, 42), WorldTypes.Tile.BUSH],
		["tree on grass", Vector2i(50, 42), WorldTypes.Tile.TREE],
	]
	for y in range(37, 49):
		for x in range(46, 56):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, -1)
	for site in sites:
		var cell: Vector2i = site[1]
		var tile: int = site[2]
		world.set_cell(cell.x, cell.y, registry.layer_for(tile), tile)
	world.notifications_enabled = true
	var saved = world.snapshot()
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.bushes_visible = true
	renderer.cloud_shadows = false # Isolate the shadows cast by objects.
	renderer.position = Vector2(16, 16)
	viewport.add_child(renderer)
	renderer.procedural_grass = false
	renderer.wind_strength = 0.0
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	await settle()
	foreground_visible(false)
	var slopes = [Vector2(-0.7, -0.8), Vector2(-0.85, 0), Vector2(0.7, 0.8)]
	var packed = {}
	var batch = renderer._visuals.mesh_objects.prop_batch
	if batch.analytic_shadows:
		# Keep the production image before splitting trees back into individual
		# meshes for the closed-volume and faceted comparisons below.
		for slope in slopes:
			renderer.sun_slope = slope
			packed[slope] = await capture(0.0, 1)
		batch.enabled = false
		renderer.refresh()
		await settle()
		foreground_visible(false)
	for slope in slopes:
		renderer.sun_slope = slope
		renderer._foliage_pass.sun.shadow_enabled = false
		var baseline = await capture(0.0, 1)
		renderer._foliage_pass.sun.shadow_enabled = true
		var shadow = await capture(0.0, 1)
		if packed.has(slope):
			for tree in [Vector2i(38, 26), Vector2i(50, 42)]:
				check(changed(packed[slope], shadow, sample_at(tree)) == 0, "combined wood keeps every fitted shadow pixel at %s" % tree)
		await check_caster_faces(shadow)
		shadow.save_png(directory.path_join("coverage-%s.png" % str(slope.x)))
		for site in sites:
			var rect = sample_at(site[1])
			var pixels = coverage(shadow, rect)
			print("OBJECT_COVERAGE ", site[0], " sun=", slope, " pixels=", pixels)
			check(coverage(baseline, rect) == 0, "unshadowed receiver is clear for " + site[0])
			if site[2] == WorldTypes.Tile.DEAD_TREE:
				check(pixels == 0, "retired bare dead-tree card casts no shadow")
			else:
				check(pixels > 2, "shadow coverage follows the object's profile for " + site[0])
		renderer.wind_strength = 1.0
		var wind_shadow = await capture(5.0, 1)
		for tree in [Vector2i(38, 26), Vector2i(50, 42)]:
			var foot = RenderFixture.root_contact_pixel(renderer, tree) + Vector2i(16,16)
			var contact = Rect2i(foot - Vector2i.ONE, Vector2i(2, 2))
			var reach = connected_shadow_reach(shadow, foot, sample_at(tree))
			print("OBJECT_CONTACT tree=", tree, " sun=", slope, " foot_pixels=", coverage(shadow, contact), " connected_reach=", reach)
			check(coverage(shadow, contact) > 0 and reach > 8.0, "tree shadows connect the foot to the canopy on floors and bare ground")
			check(changed(shadow, wind_shadow, contact) == 0, "the tree's ground contact stays fixed in wind")
			check(connected_shadow_reach(wind_shadow, foot, sample_at(tree)) > 8.0, "wind retains the connection from trunk to canopy shadow")
		renderer.wind_strength = 0.0
		renderer.procedural_grass = true
		var grass_shadow = await capture(0.0, 1)
		var grass_heights = await capture(0.0, 2)
		var grass_foot = RenderFixture.root_contact_pixel(renderer, Vector2i(50, 42)) + Vector2i(16, 16)
		var shaded_leaves = 0
		var grass_area = sample_at(Vector2i(50, 42))
		for y in range(grass_area.position.y, grass_area.end.y):
			for x in range(grass_area.position.x, grass_area.end.x):
				var pixel_height = grass_heights.get_pixel(x, y)
				if pixel_height.b > 0.99 and pixel_height.g < 0.01 and pixel_height.r > 0.05 and grass_shadow.get_pixel(x, y).r > 0.99:
					shaded_leaves += 1
		print("OBJECT_CONTACT_GRASS sun=", slope, " shaded_leaves=", shaded_leaves)
		check(coverage(grass_shadow, Rect2i(grass_foot - Vector2i.ONE, Vector2i(2, 2))) > 0 and shaded_leaves > 0, "tree contact and height-aware shadows remain visible in the meadow")
		renderer.procedural_grass = false
	await check_solar_reach()
	# Rebuilds retain the seeded shrub geometry.
	if not batch.enabled:
		batch.enabled = true
		renderer.refresh()
		await settle()
	foreground_visible(true)
	renderer.wind_strength = 1.0
	renderer.sun_slope = Vector2(-0.7, -0.8)
	await settle()
	var nodes = get_node_count()
	var builds = renderer.meshes_built
	var first = await capture(0.0)
	var second = await capture(5.0)
	first.save_png(directory.path_join("objects-rest.png"))
	second.save_png(directory.path_join("objects-wind.png"))
	check(changed(first, second, sample_at(Vector2i(10, 42))) == 0, "shrub and cast shadow stay planted in wind")
	check(first.get_data() == (await capture(WaterVisuals.CYCLE_SECONDS)).get_data(), "objects and water repeat exactly at the shared long cycle")
	check(saved == world.snapshot() and nodes == get_node_count() and builds == renderer.meshes_built, "object wind changes no simulation state, nodes or chunk builds")
	renderer.refresh()
	await settle()
	check(first.get_data() == (await capture(0.0)).get_data(), "shrubs and shadows retain their positions after rebuilds")
	# An edit near a chunk boundary updates both fence connectivity and shadows.
	for x in range(31, 34):
		world.set_cell(x, 49, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	await settle()
	foreground_visible(false)
	var seam = await capture(0.0, 1)
	world.set_cell(31, 49, WorldTypes.Layer.FENCE, -1)
	await settle()
	foreground_visible(false)
	check(changed(seam, await capture(0.0, 1), Rect2i(31 * 8 + 16, 49 * 8 + 16, 40, 32)) > 0, "fence edits update neighbouring chunk shadows")
	# Capture actual production closeups for reviewing ground contact and wind.
	foreground_visible(true)
	renderer.procedural_grass = true
	renderer.scale = Vector2.ONE * 8.0
	for surface in [["floor", Vector2i(38, 26)], ["grass", Vector2i(50, 42)]]:
		var focus = Vector2(surface[1] * 8 + Vector2i(4, 7))
		renderer.position = Vector2(viewport.size) * 0.5 - focus * 8.0
		await settle()
		for time in [0, 5]:
			(await capture(time)).save_png(directory.path_join("contact-%s-%d.png" % [surface[0], time]))
	print("OBJECT_SHADOW_RESULT: ", "PASS" if failures == 0 else "FAIL", "; ", directory)
	quit(0 if failures == 0 else 1)
