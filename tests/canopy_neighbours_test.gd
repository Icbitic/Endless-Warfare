extends SceneTree
const RenderFixture = preload("res://tests/support/render_fixture.gd")

# Regression for neighbours inside the receiver's self-shadow exit interval.
# Use actual production materials, with unchanged native alpha as the oracle.
const ORIGIN = Vector2i(16, 16)
const NATIVE_SCALE = int(WorldTypes.PIXELS_PER_UNIT)
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var ink = {}
var isolated = {}
var seam_receiver = {}

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("CANOPY_NEIGHBOURS: " + message)

func _touching_pair_seed(preset: Dictionary, a: Vector2i, b: Vector2i, margin: float) -> int:
	# Adjacent stands deliberately avoid repeated silhouettes. Keep the
	# upright receiver and require actual two-way contact with its neighbour.
	for candidate in range(256):
		if MeshObjectBuilder.variant_for(preset,a,candidate).art != "temperate:conifer": continue
		if _touching_volumes(preset, a, b, candidate, margin) == 0: continue
		if _touching_volumes(preset, b, a, candidate, margin) > 0: return candidate
	check(false, "the fixture can place two touching conifers across the seam")
	return 0

func check_fields(visuals: TileVisuals) -> void:
	var compiler = visuals.mesh_objects.canopy_neighbours
	var preset: Dictionary = visuals.mesh_objects.presets["woodland:tree"]
	var mutual_contact = false
	for base in [Vector2i.ZERO, Vector2i(-32, -32), Vector2i(33554400, -65536)]:
		var a = base + Vector2i(31, 31)
		var b = a + Vector2i.ONE
		var world = WorldData.new(0, _touching_pair_seed(preset, a, b, compiler.probe_margin))
		# Close-neighbour fixtures use the temperate conifer family at every
		# signed address, independently of the geographic species bands.
		world.climate_enabled = false
		world.notifications_enabled = false
		world.set_cell(a.x, a.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		var owner = WorldData.chunk_at(a)
		var alone = compiler.build(world.capture_region(owner), owner, visuals)
		check(alone.values.is_empty() and alone.spans.is_empty(), "an isolated tree has no self occluders or neighbour allocation")
		world.set_cell(b.x, b.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		var saved = world.snapshot()
		if not compiler.enabled:
			for root in [a, b]:
				var coords = WorldData.chunk_at(root)
				var field = compiler.build(world.capture_region(coords), coords, visuals)
				check(field.values.is_empty() and field.spans.is_empty(), "disabled neighbour shadows allocate no per-pixel ray data across signed and distant seams")
			check(saved == world.snapshot(), "disabled neighbour compilation leaves the simulation unchanged")
			continue
		var touching_sides = 0
		for root in [a, b]:
			var coords = WorldData.chunk_at(root)
			var field = compiler.build(world.capture_region(coords), coords, visuals)
			var local = Vector3i(root.x - coords.x * 32, root.y - coords.y * 32, WorldTypes.Layer.PLANT)
			check(field == compiler.build(world, coords, visuals), "bounded snapshots preserve all close-neighbour occluders")
			var reverse = WorldData.new(0, world.world_seed)
			reverse.climate_enabled = false
			for cell in [b, a]:
				reverse.set_cell(cell.x, cell.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
			check(field == compiler.build(reverse.capture_region(coords), coords, visuals), "registration does not depend on chunk insertion order")
			var other: Vector2i = b if root == a else a
			var expected = _touching_volumes(preset, root, other, world.world_seed, compiler.probe_margin)
			var span: Vector2i = field.spans.get(local, Vector2i.ZERO)
			check(span.y == expected and field.spans.has(local) == (expected > 0),
				"each receiver registers exactly the neighbouring volumes within its shadow probe")
			if expected == 0:
				check(field.values.is_empty(), "a separated crown allocates no nearby shadow data")
				continue
			check(field.width == 1024 and field.values.size() == field.height * field.width * 16,
				"nonempty RGBA32F fields use the shadow shader's 1024-texel row stride")
			touching_sides += 1
			var data: PackedFloat32Array = field.values.to_float32_array()
			for index in range(span.y):
				var first = (span.x + index * 3) * 4
				for component in range(12):
					check(is_finite(data[first + component]) and absf(data[first + component]) < 100.0,
						"native-relative volume transforms remain bounded at distant signed world coordinates")
		check(touching_sides > 0, "each signed chunk seam exercises a genuine crown contact")
		mutual_contact = mutual_contact or touching_sides == 2
		check(saved == world.snapshot(), "building neighbour data never mutates world state")
		world.set_cell(b.x, b.y, WorldTypes.Layer.PLANT, -1)
		check(compiler.build(world.capture_region(owner), owner, visuals).values.is_empty(), "removing a tree removes all its local shadow contributions")
	if compiler.enabled: check(mutual_contact, "touching crowns register across a chunk seam in both directions")

func _touching_volumes(preset: Dictionary, root: Vector2i, other: Vector2i, seed_value: int, margin: float) -> int:
	# Work directly in a frame centred on the receiver. Narrow and low
	# crowns can be close enough for one receiver's probe but not the other's.
	var receiver = MeshObjectBuilder.variant_for(preset,root,seed_value)
	var caster = MeshObjectBuilder.variant_for(preset,other,seed_value)
	var here = MeshObjectBuilder.transform_for(preset,receiver,Vector2i.ZERO,root,seed_value)
	var there = MeshObjectBuilder.transform_for(preset,caster,other-root,other,seed_value)
	var reach = (here * receiver.neighbour.bounds as AABB).grow(margin * here.basis.x.length())
	var count = 0
	for shape: Transform3D in caster.neighbour.ellipsoids:
		if reach.intersects(there * shape * AABB(-Vector3.ONE, Vector3.ONE * 2.0)): count += 1
	return count

func capture(debug: int, local_shadows: bool) -> Image:
	# Environment channel 5 replaces the whole frame with the cloud mask.
	# Select the neighbour mask directly on the tree material.
	renderer.set_presentation_parameter("environment_debug", 1 if debug != 0 else 0)
	renderer.set_presentation_parameter("lightloom_shadow_debug", debug)
	renderer.set_presentation_parameter("canopy_local_shadows", local_shadows)
	for frame in range(3):
		await process_frame
		RenderingServer.force_draw(false)
	return viewport.get_texture().get_image()

func _run() -> void:
	var visuals = TileVisuals.new()
	check_fields(visuals)
	if DisplayServer.get_name() == "headless":
		print("CANOPY_NEIGHBOURS_RESULT: ", "PASS" if failures == 0 else "FAIL", "; CPU fields")
		quit(0 if failures == 0 else 1)
		return
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://canopy-neighbours"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544) * NATIVE_SCALE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.position = Vector2(ORIGIN) * NATIVE_SCALE
	renderer.scale = Vector2.ONE * NATIVE_SCALE
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	renderer.procedural_grass = false
	renderer.water_effects = false
	viewport.add_child(renderer)
	var preset: Dictionary = visuals.mesh_objects.presets["woodland:tree"]
	var world = WorldData.new(64, _touching_pair_seed(preset, Vector2i(31, 17), Vector2i(32, 17),
		visuals.mesh_objects.canopy_neighbours.probe_margin))
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	var sites: Array[Vector2i] = [Vector2i(10, 14), Vector2i(11, 14), Vector2i(31, 17), Vector2i(32, 17),
		Vector2i(48, 16), Vector2i(48, 17), Vector2i(10, 40), Vector2i(28, 41), Vector2i(31, 40), Vector2i(32, 41)]
	var definitions: Dictionary = {}
	for entry: Dictionary in visuals.mesh_objects.lightloom_entries:
		definitions[entry.bundle.id] = entry.bundle.manifest
	for site in sites:
		world.set_cell(site.x, site.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		var variant = MeshObjectBuilder.variant_for(preset, site, world.world_seed)
		var definition: Dictionary = definitions[variant.art]
		var art: Image = load(definition.art).get_image()
		var origin = (site * WorldTypes.CELL_SIZE + ORIGIN + Vector2i(preset.anchor)) * NATIVE_SCALE - Vector2i(definition.root[0], definition.root[1])
		for y in range(art.get_height()):
			for x in range(art.get_width()):
				if art.get_pixel(x, y).a > 0.5:
					ink[origin + Vector2i(x, y)] = true
					if site == Vector2i(10, 40):
						isolated[origin + Vector2i(x, y)] = true
					if site == Vector2i(31, 17):
						seam_receiver[origin + Vector2i(x, y)] = true
	world.notifications_enabled = true
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	var deadline = Time.get_ticks_msec() + 15000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(renderer.is_idle(), "neighbour fixture settles")
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var restored = 0
	var outside = 0
	var isolated_changes = 0
	var signatures = {}
	var cast_signatures = {}
	var frames = []
	for elevation in [25.0, 55.0, 80.0]:
		for index in range(8):
			var direction = Vector2.from_angle(index * TAU / 8.0)
			renderer.sun_slope = Vector2(direction.x, direction.y / FoliageChunkBuilder.GROUND_SCALE) / tan(deg_to_rad(elevation))
			var old = await capture(2, false)
			var fixed = await capture(2, true)
			cast_signatures[hash((await capture(1, true)).get_data())] = true
			var changed = 0
			for y in range(old.get_height()):
				for x in range(old.get_width()):
					var point = Vector2i(x, y)
					var delta = old.get_pixelv(point).r - fixed.get_pixelv(point).r
					if delta > 0.25:
						restored += 1
						changed += 1
					outside += int(absf(delta) > 0.005 and not ink.has(point))
					isolated_changes += int(absf(delta) > 0.005 and isolated.has(point))
			var mask = fixed
			var samples = PackedByteArray()
			for point in ink:
				samples.append(roundi(mask.get_pixelv(point).r * 255.0))
			signatures[hash(samples)] = true
			var name = "sun-%02d-%03d.png" % [int(elevation), index * 45]
			(await capture(0, true)).save_png(directory.path_join(name))
			frames.append({"frame": name, "restored_pixels": changed})
	var graphic = not visuals.mesh_objects.canopy_neighbours.enabled
	check(restored == 0 if graphic else restored > 0, "touching crowns receive the configured neighbour shadow inside their source ink")
	check(outside == 0 and isolated_changes == 0, "new receiving affects neighbouring tree ink only, never terrain or isolated crowns")
	check(signatures.size() == 1 if graphic else signatures.size() >= 20, "the local receiver mask follows sun direction when enabled")
	check(cast_signatures.size() >= 20, "real directional shadow maps respond around the full sun orbit independently of the local supplement")
	renderer.sun_slope = Vector2(-0.7, -0.8)
	(await capture(0, false)).save_png(directory.path_join("before.png"))
	(await capture(0, true)).save_png(directory.path_join("after.png"))
	(await capture(2, true)).save_png(directory.path_join("local-shadow-mask.png"))
	renderer._foliage_pass.sun.shadow_enabled = false
	var disabled = await capture(1, true)
	check(disabled.get_data() == (await capture(1, false)).get_data(), "disabling directional shadows also disables the local receiving supplement")
	renderer._foliage_pass.sun.shadow_enabled = true
	renderer.foliage_lighting = false
	var unlit = await capture(0, true)
	check(unlit.get_data() == (await capture(0, false)).get_data(), "unlit rendering preserves the exact native source pigments")
	renderer.foliage_lighting = true
	var focus = Vector2i(31, 16) * 8
	var area = Rect2i(focus - Vector2i(40, 40), Vector2i(80, 80))
	var reference = {}
	var worst = 0
	for relative in [false, true]:
		renderer._foliage_pass.camera_relative = relative
		for zoom in [1.0, 1.1, 1.25, 1.5, 2.0, 3.25, 5.0, 6.0]:
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(viewport.size) * 0.5 - Vector2(focus) * zoom
			await capture(2, true)
			var view = renderer._foliage_pass
			# Label each raster by its native pixel pitch and compare the same
			# world-space receiver patch, including the gaps in the crown.
			var stride = view._art_stride
			var scale = NATIVE_SCALE / stride
			var start = ((Vector2(area.position) - view._last_rect.position) * scale).ceil()
			var end = ((Vector2(area.end) - view._last_rect.position) * scale).floor()
			var native = view.viewport.get_texture().get_image().get_region(Rect2i(start, end - start))
			if not reference.has(stride): reference[stride] = native
			var baseline: Image = reference[stride]
			check(native.get_size() == baseline.get_size(), "canopy comparison retains the same world extent")
			for y in range(native.get_height()):
				for x in range(native.get_width()):
					worst = maxi(worst, roundi(absf(native.get_pixel(x, y).r - baseline.get_pixel(x, y).r) * 255.0))
	check(reference.size() == 3, "close-neighbour comparison covers full, two-thirds, and half resolution")
	check(worst <= 1, "native close-neighbour visibility is invariant under zoom and floating camera origin")
	check(saved == world.snapshot() and builds == renderer.meshes_built and nodes == get_node_count(), "sun and zoom changes need no nodes, chunk rebuilds or simulation changes")
	# Exercise live invalidation as well as the worker's pure build contract.
	renderer.scale = Vector2.ONE * NATIVE_SCALE
	renderer.position = Vector2(ORIGIN) * NATIVE_SCALE
	renderer._foliage_pass.camera_relative = false
	world.set_cell(32, 17, WorldTypes.Layer.PLANT, -1)
	deadline = Time.get_ticks_msec() + 15000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(renderer.is_idle(), "removing the neighbour settles across the chunk seam")
	var removed = await capture(2, true)
	var stale = 0
	for point in seam_receiver:
		stale += int(removed.get_pixelv(point).r < 0.995)
	check(stale == 0, "deleting the adjacent root clears its local shadow across the chunk seam")
	FileAccess.open(directory.path_join("results.json"), FileAccess.WRITE).store_string(JSON.stringify({
		"frames": frames, "restored_pixels": restored, "outside_tree_changes": outside, "isolated_changes": isolated_changes,
		"sun_signatures": signatures.size(), "zoom_error": worst, "stale_after_removal": stale, "failures": failures}, "\t") + "\n")
	print("CANOPY_NEIGHBOURS_RESULT: ", "PASS" if failures == 0 else "FAIL", "; restored=", restored,
		"; outside=", outside, "; isolated=", isolated_changes, "; sun_signatures=", signatures.size(), "; zoom_error=", worst)
	quit(0 if failures == 0 else 1)
