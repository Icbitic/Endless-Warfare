extends SceneTree

var failures = 0
var renderer: WorldRenderer
var view: SubViewport
var directory = "res://builds/validation/lightloom_game_test"

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("LIGHTLOOM_GAME: " + message)

func frame(name: String) -> void:
	# Wait for chunk geometry and cached shadow receivers before sampling light.
	var deadline = Time.get_ticks_msec()+30000
	await process_frame
	while not renderer.is_idle() and Time.get_ticks_msec()<deadline: await process_frame
	check(renderer.is_idle(),"lighting and chunks settle before capture "+name)
	for i in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	check(view.get_texture().get_image().save_png(directory.path_join(name + ".png")) == OK, "capture " + name)

func direction(angle: float, elevation: float) -> Vector3:
	var source = atan2(-0.8 * FoliageChunkBuilder.GROUND_SCALE, -0.7) + deg_to_rad(angle)
	var height = deg_to_rad(elevation)
	return Vector3(cos(source) * cos(height), sin(height), sin(source) * cos(height))

func sample_light() -> Array[float]:
	var image = view.get_texture().get_image()
	var values: Array[float] = []
	# Quiet ground, open water and the spring with its reflected rocks
	# follow the same radiance controls.
	for area in [Rect2i(750,320,100,60), Rect2i(100,950,200,70), Rect2i(1050,25,100,60)]:
		var total = 0.0
		for y in range(area.position.y, area.end.y, 4):
			for x in range(area.position.x, area.end.x, 4):
				var c = image.get_pixel(x,y)
				total += c.r + c.g + c.b
		values.append(total)
	return values

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(1600, 1100)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * 4.0
	renderer.position = Vector2(view.size) * 0.5 - Vector2(164, 256) * 32.0
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	renderer.environmental_animation = false
	renderer.bushes_visible = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var fixture = IslandFixture.survey()
	var world: WorldData = fixture.world
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 30000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "production chunks settle")
	var library = renderer._visuals.mesh_objects
	check(library.presets["woodland:tree"].variants.size() == 21, "all registered temperate conifers are active")
	var tree_preset: Dictionary = library.presets["woodland:tree"]
	check(WorldTypes.CELL_PIXELS == 16 and tree_preset.presentation_scale == Vector3.ONE / WorldTypes.PIXELS_PER_UNIT, "one authored texel per rendered pixel at 16px per cell")
	for variant in tree_preset.variants:
		check(variant.scale == Vector2.ONE, "all current variants share the same display scale")
		var transform = MeshObjectBuilder.transform_for(tree_preset, variant, Vector2i(3, 5), Vector2i(3, 5), world.world_seed)
		check(transform.basis.get_scale().is_equal_approx(tree_preset.presentation_scale), "tree and shadow parts share one native pixel basis")
		check(is_equal_approx(transform.origin.x, 28.0) and is_equal_approx(transform.origin.z, 48.0 * FoliageChunkBuilder.GROUND_SCALE), "resizing preserves the logical root anchor")
	check(library.grass_mesh != null and library.canopy_neighbours.enabled, "quiet meadow and external crown shadows remain enabled")
	var roots: Array[Vector2i] = []
	var appearances: Dictionary = {}
	var crowns = {}
	for coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for local in chunk.objects:
			if chunk.objects[local] not in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE]: continue
			var cell: Vector2i = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			roots.append(cell)
			if chunk.objects[local] == WorldTypes.Tile.TREE:
				var art: String = MeshObjectBuilder.variant_for(tree_preset, cell, world.world_seed).art
				crowns[cell] = art
				appearances[art] = appearances.get(art, 0) + 1
	var grouped = 0
	var close_pairs = 0
	var same_crown = 0
	for cell in roots:
		var has_neighbour = false
		for other in roots:
			if cell == other: continue
			var distance = cell.distance_squared_to(other)
			check(distance >= pow(TerrainGenerationProfile.DEFAULTS.tree_spacing, 2.0), "root spacing holds across all chunk boundaries")
			if distance <= 30.25:
				has_neighbour = true
				if cell < other and crowns.has(cell) and crowns.has(other):
					close_pairs += 1
					same_crown += int(crowns[cell] == crowns[other])
		grouped += int(has_neighbour)
	check(grouped > roots.size() * 0.75, "most roots form woodland stands while allowing scattered edge trees")
	check(same_crown < 0.06 * close_pairs, "fewer than 6% of nearby living pairs repeat the same silhouette")
	check(appearances.size() == tree_preset.variants.size(), "the rendered island uses every conifer silhouette")
	# A single stand can naturally favour a shape. Exercise the same root cells
	# across multiple seeds to measure the family mix independently of placement.
	var samples = appearances.duplicate()
	for offset in range(1, 16):
		for cell in crowns:
			var id = MeshObjectBuilder.variant_for(tree_preset, cell, world.world_seed + offset).art
			samples[id] = samples.get(id, 0) + 1
	var full = samples.get("temperate:conifer-full", 0)
	var twin = samples.get("temperate:conifer-twin", 0)
	var bent = samples.get("temperate:conifer-windswept", 0)
	var bell = samples.get("temperate:conifer-bell", 0)
	var mature_count = samples.values().reduce(func(a,b): return a+b,0)
	var rounded = samples.get("temperate:conifer-dome", 0) + samples.get("temperate:conifer-column", 0)
	rounded += samples.get("temperate:conifer-balsam", 0) + samples.get("temperate:conifer-button", 0)
	check(full > 0 and twin > 0 and bent > 0
		and samples.get("temperate:conifer", 0) > samples.get("temperate:conifer-narrow", 0)
		and twin + full < 0.25 * mature_count and bent < 0.10 * mature_count
		and rounded > mature_count * 0.20 and bell + rounded > full + bent and full + bent < 0.20 * mature_count
		and samples.values().max() < mature_count * 0.23,
		"upright and domed firs lead the stand with paired leaders and wind-bent crowns as accents")
	var nearby = {}
	# Check the mature stand in the actual camera frame, west of its centre.
	var stand = Rect2i(144,240,24,16)
	for cell in roots:
		if not stand.has_point(cell) or world.get_cell(cell.x,cell.y,WorldTypes.Layer.PLANT) != WorldTypes.Tile.TREE: continue
		var art: String = MeshObjectBuilder.variant_for(tree_preset,cell,world.world_seed).art
		nearby[art] = nearby.get(art,0)+1
		check(MeshObjectBuilder.variant_for(tree_preset,cell+Vector2i(WorldGeography.CIRCUMFERENCE,0),world.world_seed).art == art,
			"tree silhouettes repeat at the cylindrical seam")
	var total = nearby.values().reduce(func(a,b): return a+b,0)
	check(total >= 8 and nearby.size() >= 3 and nearby.values().max() <= total*0.62,
		"one inspected temperate stand has several distinct leaders without a dominant repeated silhouette")
	for entry in library.lightloom_entries:
		var bundle: Dictionary = entry.bundle
		check(bundle.native_size.x % 2 == 0 and bundle.native_size.y > 0, "every tree has an even-width native pixel grid")
		check(bundle.material.get_shader_parameter("lightloom_native_size") == bundle.native_size, "native geometry and lighting share each sprite's pixel grid")
		check(not entry.has("levels") and bundle.manifest.art.begins_with("res://asset/vegetation/lightloom/"), "trees load their registered native artwork")
		var arrays = bundle.visible.surface_get_arrays(0)
		var pixel_grid = true
		for point: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			var projected = Vector2(point.x + bundle.pixel_root.x,
				bundle.pixel_root.y - point.dot(Vector3(0, 0.5735764364, -0.8191520443)))
			pixel_grid = pixel_grid and (projected - Vector2.ONE * 0.5).distance_to((projected - Vector2.ONE * 0.5).round()) < 0.0001
		check(pixel_grid, "every projected tree pixel is on the unchanged one-native-pixel grid")
		var paint: Image = entry.bundle.material.get_shader_parameter("tree_art").get_image()
		check(paint.get_size() == bundle.native_size, "the material holds a single native drawing at every sun angle")
		check(bundle.shadow.get_surface_count() == 1, "one closed cast volume is present")
	await frame("default")
	var builds = renderer.meshes_built
	var snapshot = world.snapshot()
	var saved: Array = []
	for elevation in [15.0, 39.768581270528, 70.0]:
		for angle in range(0, 360, 45):
			renderer._foliage_pass.set_light_direction(direction(angle, elevation))
			var name = "sun-%03d-%02d" % [angle, roundi(elevation)]
			await frame(name)
			saved.append(name)
	for pose in [[22.5, 52.0], [135.0, -45.0], [0.0, 90.0]]:
		renderer._foliage_pass.set_light_direction(direction(pose[0], pose[1]))
		await frame("pose-%.1f-%.1f" % [pose[0], pose[1]])
	renderer._foliage_pass.set_light_direction(direction(22.5, 52.0))
	await frame("radiance-neutral")
	var neutral = library.lightloom_entries[0].bundle.material.get_shader_parameter("tree_art").get_image().get_data()
	var bright_world = sample_light()
	renderer.sun_energy = 0.5
	renderer.sun_color = Color("ffd49a")
	await frame("warm-half")
	var warm_world = sample_light()
	for i in range(bright_world.size()): check(warm_world[i] < bright_world[i] * 0.95, "terrain, water and structures respond to sunlight energy and tint")
	check(library.lightloom_entries[0].bundle.material.get_shader_parameter("tree_art").get_image().get_data() == neutral, "tint and strength do not recolour the source artwork")
	renderer.sun_energy = 0.0
	await frame("ambient-only")
	var ambient_world = sample_light()
	for i in range(warm_world.size()): check(ambient_world[i] > 0.0 and ambient_world[i] < warm_world[i], "sky fill remains when direct sun is absent")
	renderer.ambient_fill = 0.0
	await frame("no-light")
	var dark_world = sample_light()
	for i in range(ambient_world.size()): check(dark_world[i] < ambient_world[i] * 0.02, "ambient control is shared by the whole overworld")
	renderer.ambient_fill = 1.0
	renderer.sun_energy = 1.0
	renderer.sun_color = Color.WHITE
	# Repeating the same direction and changing zoom cannot advance pigment history.
	for zoom in [4.0, 6.43846, 8.0]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * 0.5 - Vector2(164, 256) * 8.0 * zoom
		renderer._foliage_pass.set_light_direction(direction(22.5, 52.0))
		await frame("zoom-%.3f" % zoom)
		check(library.lightloom_entries[0].bundle.material.get_shader_parameter("tree_art").get_image().get_data() == neutral, "zoom and repeated light input preserve the source artwork")
	check(world.snapshot() == snapshot and renderer.meshes_built == builds, "light controls and zoom leave simulation and chunk geometry unchanged")
	var shape = library.lightloom_entries[0].bundle
	var visible_id: int = shape.visible.get_instance_id()
	var shadow_id: int = shape.shadow.get_instance_id()
	var fixed_paint: Array[PackedByteArray] = []
	for entry in library.lightloom_entries: fixed_paint.append(entry.bundle.material.get_shader_parameter("tree_art").get_image().get_data())
	for width in [100, 200, 339, 340, 350, 500]:
		var zoom = float(view.size.x) / (width * 8.0)
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * 0.5 - Vector2(164, 256) * 8.0 * zoom
		renderer._update_visible_chunks()
		check(renderer.tree_detail == (40 if width < 340 else 0), "zoom preserves original resolution until the documented 340-cell tree handoff")
		for index in range(library.lightloom_entries.size()):
			check(library.lightloom_entries[index].bundle.material.get_shader_parameter("tree_art").get_image().get_data() == fixed_paint[index],
				"zoom cannot replace or reprocess any tree's original artwork")
		check(shape.visible.get_instance_id() == visible_id and shape.shadow.get_instance_id() == shadow_id,
			"zoom preserves the original geometry, root and shadows")
	var report = {"production_renderer": true, "variants": library.lightloom_entries.size(), "roots": roots.size(),
		"grouped_roots": grouped, "matching_pairs": same_crown, "nearby_pairs": close_pairs,
		"shapes_used": appearances.keys(), "sun_poses": saved.size() + 3,
		"single_tree_paint": true, "stability": true, "geometry_rebuilt": false,
		"tree_canvases": library.lightloom_entries.map(func(entry): return entry.bundle.manifest.native_size), "adaptive_tree_resolution": false, "individual_tree_cutoff_cells": 340,
		"fixed_artwork_across_zoom": true, "cell_native": WorldTypes.CELL_PIXELS, "native_pixel_basis": LightloomTreeGeometry.DISPLAY_SCALE,
		"overworld_radiance": true, "ambient_shared": true, "failures": failures}
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("LIGHTLOOM_GAME_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", JSON.stringify(report))
	quit(0 if failures == 0 else 1)
