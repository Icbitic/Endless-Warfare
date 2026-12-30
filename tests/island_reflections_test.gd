extends SceneTree

# Isolate native 8/16/24px shoreline props in the production planar pass.
var renderer: WorldRenderer
var view: SubViewport
var failures = 0
var directory = "res://builds/validation/island_reflections_test"
var records = []

func _initialize() -> void: call_deferred("_run")
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("ISLAND_REFLECTION: " + message)

func _check_scaled_shore_reach() -> void:
	var tree = PackedFloat32Array()
	tree.resize(FoliageChunkBuilder.INSTANCE_FLOATS)
	tree[0] = LightloomTreeGeometry.DISPLAY_SCALE
	tree[5] = LightloomTreeGeometry.DISPLAY_SCALE
	tree[10] = LightloomTreeGeometry.DISPLAY_SCALE
	tree[3] = 4.0
	tree[11] = 8.0 * FoliageChunkBuilder.GROUND_SCALE
	var shore = PackedByteArray()
	shore.resize(WaterSurfaceBuilder.FIELD_SIZE ** 2 * 4)
	var index = (WaterSurfaceBuilder.FIELD_SIZE + 1) * 4 + 1
	var part = {"reflection_extent": 48.0}
	check(not WoodlandPropBatch.can_reflect(part, tree, 0, shore), "inland trees are omitted from the shoreline reflection batch")
	shore[index] = 55 # About 64 world units from water, between the two reaches.
	check(not WoodlandPropBatch.can_reflect(part, tree, 0, shore), "half-size tree cannot reach distant water")
	var large = tree.duplicate()
	large[0] = 1.0
	large[5] = 1.0
	large[10] = 1.0
	check(WoodlandPropBatch.can_reflect(part, large, 0, shore), "full-size tree can reach water from the same root")
	shore[index] = 75
	check(WoodlandPropBatch.can_reflect(part, tree, 0, shore), "a tree near water keeps its full conservative reflection reach")
	shore[index] = 0
	var job := ChunkMeshJob.new()
	job.water = WaterSurfaceBuilder.Fields.new()
	job.water.surface = shore
	var across := job._foliage_shore([{"bounds": Rect2i(-20, 0, 16, 16)}])
	check(WoodlandPropBatch.can_reflect(part, tree, 0, across), "nearby spring in the next chunk keeps a mirrored crown")
	check(not job.water_bounds.has_area(), "the neighbouring chunk owns that pool")
	var local := job._foliage_shore([{"bounds": Rect2i(-4, 0, 16, 16)}])
	check(job.water_bounds == Rect2(0, 0, 6, 8), "a spring on dry terrain activates its part of the mirror")
	check(shore[index] == 0 and local[index] >= 128, "spring clearance does not change sea depth or shore distance")
	check(local[(WaterSurfaceBuilder.FIELD_SIZE * 31 + 31) * 4 + 1] == 0, "distant dry roots stay culled")
	tree[5] *= 0.5
	check(WoodlandPropBatch.can_reflect(part, tree, 0, shore), "unevenly scaled shapes use the conservative reflection path")

func _check_shadow_reach() -> void:
	var source = PackedFloat32Array()
	for x in [-40.0, 0.0, 40.0]:
		MeshObjectBuilder._append(source, Transform3D(Basis.IDENTITY, Vector3(x, 0, 0)), Vector4.ZERO)
	var frame = Rect2(-8, -8, 16, 16)
	var extents = PackedVector3Array([Vector3(3.0, 16.0, 16.0)])
	var origins = PackedVector3Array([Vector3.ZERO])
	var chunks = [{0: source}]
	var stride = FoliageChunkBuilder.INSTANCE_FLOATS
	var roots: PackedFloat32Array = ChunkMeshBuffer.tree_shadow_instances(chunks, origins, extents, frame, Vector2.ZERO)[0]
	check(roots.size() == stride and roots[3] == 0.0, "the high sun only needs the tree over the receiver window")
	for direction in [Vector2.RIGHT, Vector2.LEFT]:
		roots = ChunkMeshBuffer.tree_shadow_instances(chunks, origins, extents, frame, direction * 3.0)[0]
		var edge = stride if direction.x > 0.0 else 0
		check(roots.size() == stride * 2 and roots[edge+3] == direction.x * 40.0,
			"an offscreen crown on the sunward side can shade the visible shoreline")
	roots = ChunkMeshBuffer.tree_shadow_instances(chunks, origins, extents, frame, Vector2.INF)[0]
	check(roots == source, "horizon lighting restores the original roots")
	chunks.append({0: source})
	origins.append(Vector3(-40, 1, 2))
	roots = ChunkMeshBuffer.tree_shadow_instances(chunks, origins, extents, frame, Vector2.ZERO)[0]
	check(roots.size() == stride * 2 and Vector3(roots[stride+3], roots[stride+7], roots[stride+11]) == Vector3(0, 1, 2),
		"repeated shapes share a draw and keep their own offsets across chunk boundaries")
	origins[1] = Vector3(200, 1, 2)
	roots = ChunkMeshBuffer.tree_shadow_instances(chunks, origins, extents, frame, Vector2.ZERO)[0]
	check(roots.size() == stride, "the rebased chunk outside shadow reach contributes no instances")

func capture() -> Image:
	for n in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	return view.get_texture().get_image()

func fixture() -> WorldData:
	var world = WorldData.new(96,99)
	world.notifications_enabled = false
	for cy in range(3):
		for cx in range(3):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			for y in range(32):
				for x in range(32):
					var p = Vector2i(cx*32+x,cy*32+y)
					var i = y*32+x
					chunk.terrain[i] = WorldTypes.Tile.LAND if p.y < 32 else WorldTypes.Tile.WATER
					chunk.elevation[i] = 3.0 if p.y < 32 else -2.0
			world.chunks[Vector2i(cx,cy)] = chunk
	return world

func add_prop(kind: String, cell: Vector2i, depth: float = 0.0) -> Array[GeometryInstance3D]:
	var visuals = renderer._visuals
	var library = visuals.mesh_objects
	var coords = WorldData.chunk_at(cell)
	var holder: Node3D = renderer._foliage_pass.chunks[coords].node
	var cells: Array[PackedInt32Array] = []
	for layer in range(WorldTypes.LAYER_COUNT):
		var blank = PackedInt32Array()
		blank.resize(34*34)
		blank.fill(-1)
		cells.append(blank)
	var details: Array[Dictionary] = [{"cell":cell,"preset":"detail:"+kind,"water_depth":depth}]
	var buffers = MeshObjectBuilder.build(cells,coords,visuals,99,{},details)
	var result: Array[GeometryInstance3D] = []
	var batches = library.prop_batch.build(buffers, library.batches)
	var views = renderer._foliage_pass._install_prop_batches(holder, batches, null,
		renderer._foliage_pass.chunks[coords].object_materials, null)
	result.append_array(views.visible)
	result.append_array(views.reflecting)
	for i in range(buffers.size()):
		if buffers[i].is_empty(): continue
		if batches.get("handled", {}).has(i): continue
		var part: Dictionary = library.batches[i]
		var instance = renderer._foliage_pass._instances(part.mesh,buffers[i],part.material)
		instance.layers = WaterReflectionPass.WORLD_LAYER
		if part.get("water_reflection",true): instance.layers |= WaterReflectionPass.REFLECTION_LAYER
		instance.cast_shadow = part.shadow
		holder.add_child(instance)
		result.append(instance)
	return result

# Change only the plant clock. The visible shore moves while the mirror
# keeps the exact same pose. Surface waves have their own clock.
func _check_anchored_mirror() -> void:
	renderer.environmental_animation = true
	var without = (await capture()).get_region(Rect2i(0, 290, view.size.x, 110)).get_data()
	var plants = add_prop("reeds", Vector2i(35,31)) + add_prop("tropical-fern", Vector2i(52,31))
	var mirror = renderer._foliage_pass.water_reflection_pass.viewport
	var area = Rect2i(0, 290, view.size.x, 110)
	var rest = (await capture()).get_region(area).get_data()
	var fixed = mirror.get_texture().get_image().get_data()
	check(not plants.is_empty() and rest != without, "the tested bank contains visible vegetation")
	for t in [3.0, 12.25, 20.0, 36.5]:
		renderer.set_presentation_parameter("prop_motion_time", t)
		var frame = await capture()
		check(rest == frame.get_region(area).get_data(), "wind keeps reeds and fern tips still at %s" % t)
		check(mirror.get_texture().get_image().get_data() == fixed, "wind leaves reflected foliage still at %s" % t)
	for plant in plants: plant.visible = false
	renderer.set_presentation_parameter("prop_motion_time", -1.0)
	renderer.environmental_animation = false
	await capture()

func _rain_zoom_frame() -> Image:
	RenderingServer.force_draw(false)
	var pass_view = renderer._foliage_pass
	# Cover the inland pool below the eastern conifers in the seed 99 fixture.
	# Read the same world pixels before and after the mirror target resizes.
	var scale = WorldTypes.PIXELS_PER_UNIT / pass_view._art_stride
	var origin = (Vector2(1464,1616) - pass_view._last_rect.position) * scale
	var patch = Rect2i(Vector2i(origin.round()), Vector2i((Vector2(128,96) * scale).round()))
	check(Rect2i(Vector2i.ZERO,pass_view.viewport.size).encloses(patch), "rain sample covers actual terrain at each zoom")
	return pass_view.viewport.get_texture().get_image().get_region(patch)

func _check_tree_paint_bounds(foliage: FoliageViewport) -> void:
	var rect = foliage._last_rect
	var mirror = foliage.water_reflection_pass.viewport
	var ground = foliage.viewport.get_texture().get_image().get_data()
	var water = mirror.get_texture().get_image().get_data()
	# Include every retained caster, mirror and painting without moving either camera.
	foliage._sync_tree_paint(rect.grow(8192.0))
	RenderingServer.force_draw(false)
	check(foliage.viewport.get_texture().get_image().get_data() == ground, "culling preserves ground, canopy and shadow pixels")
	check(mirror.get_texture().get_image().get_data() == water, "culling preserves all mirror pixels")
	foliage._sync_tree_paint(rect)

func _check_tree_paint_receivers(foliage: FoliageViewport) -> void:
	renderer.water_reflections = false
	renderer.set_presentation_parameter("lightloom_shadow_debug", 1)
	renderer._process(0.0)
	var compact = _rain_zoom_frame().get_data()
	var entries = []
	for entry in foliage.chunks.values():
		if not entry.node.visible or not entry.compact_tree_paint: continue
		entries.append(entry)
		foliage._set_compact_paint(entry, false)
		check(entry.live_trees.keys().any(func(view): return view.material_override.shader == LightloomReceiverCache.CachedShader),
			"reference keeps the same computed receivers on the native pixel quads")
	var native = _rain_zoom_frame().get_data()
	for entry in entries:
		foliage._set_compact_paint(entry, true)
	var maximum_error = 0
	for channel in range(compact.size()):
		maximum_error = maxi(maximum_error, absi(int(compact[channel]) - int(native[channel])))
	check(not entries.is_empty() and maximum_error <= 3,
		"shared canopy quads retain fitted shadow probes (maximum error %d)" % maximum_error)
	renderer.set_presentation_parameter("lightloom_shadow_debug", 0)
	renderer.water_reflections = true

func _check_mirror_grid(focus: Vector2) -> void:
	var original = view.size
	var foliage = renderer._foliage_pass
	var mirror = foliage.water_reflection_pass
	renderer.water_reflections = true
	# The same lamp, tree or stall should keep the same sampling interval
	# in the puddle when a larger target is allocated around the viewport.
	for size in [Vector2i(1280,800), Vector2i(1920,1080), Vector2i(1440,900)]:
		var scaled = size == Vector2i(1440,900)
		view.size = size
		view.size_2d_override_stretch = scaled
		view.size_2d_override = Vector2i(1280,800) if scaled else Vector2i.ZERO
		var logical_size = view.get_visible_rect().size
		var first = Vector2i.ZERO
		var spacing = 0.0
		var allocations: Dictionary[int, Vector2i] = {}
		for density in [0.75,0.752,0.20,0.40,0.51,0.9,1.0,1.006,1.125,1.15,1.2,1.21,1.36,1.57,1.34,1.125,0.75]:
			var zoom = WorldTypes.PIXELS_PER_UNIT / density
			renderer.scale = Vector2.ONE * zoom
			renderer.position = logical_size * 0.5 - focus * zoom
			renderer._process(0.0)
			var target = mirror.viewport.size
			var pitch = mirror.camera.size / target.y / foliage._art_stride
			if first == Vector2i.ZERO:
				first = target
				spacing = pitch
			elif density >= 0.75 and density <= 0.752:
				check(target == first, "a small zoom at the starting scale reuses the mirror")
			# Crossing from stride 1 to 1.5 changes pitch, while
			# both targets retain the same dimensions until the next band.
			var span = density / foliage._art_stride
			# At close zoom the mirror can shrink, but its world-space pitch
			# must stay fixed across the quarter and half-width boundaries.
			var band = 0 if density < 0.8 else 1
			if density <= 0.50: band = -2 if density <= 0.25 else -1
			if density > 1.01: band = 2 if scaled and density <= 1.125 else 3
			if allocations.has(band):
				check(target == allocations[band], "matching zoom crops reuse their mirror size")
			allocations[band] = target
			check(foliage.viewport.size.x >= logical_size.x * span and foliage.viewport.size.y >= logical_size.y * span,
				"each render crop includes all four edges of the view")
			check(is_equal_approx(pitch,spacing), "reflections stay on the same grid across a resize at " + str(size))
			check(maxi(target.x,target.y) <= WaterReflectionPass.MAX_SIDE, "rain mirror remains bounded")
			check(is_equal_approx(roundf(FoliageViewport.NATIVE_VIEW_STEP / pitch), FoliageViewport.NATIVE_VIEW_STEP / pitch),
				"a snapped camera step advances the mirror by whole pixels")
		check(allocations[0].x < allocations[1].x and allocations[1].x < allocations[3].x,
			"smaller native views retain compact targets")
		if scaled:
			check(allocations[1].x < allocations[2].x and allocations[2].x < allocations[3].x,
				"physical 1:1 uses the intermediate crop at a 9/8 window stretch")
	view.size_2d_override = Vector2i.ZERO
	view.size_2d_override_stretch = false
	view.size = original

func _check_wide_reflection_playback(focus: Vector2) -> void:
	var mirror = renderer._foliage_pass.water_reflection_pass
	renderer.water_reflections = true
	renderer.environmental_animation = true
	renderer.set_animation_time(12.0)
	mirror.playback = true
	var zoom = float(view.size.x) / (100.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * zoom
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE,
		"a new wide camera schedules its mirror on the first draw")
	check(mirror._refresh_interval_usec == WaterReflectionPass.WIDE_REFRESH_USEC,
		"wide playback retains its usual reflection cadence at native art resolution")
	_rain_zoom_frame()
	# Uploads inside the wider rectangle also refresh the mirror. Wait for
	# them before testing how it behaves with the camera holding still.
	renderer.set_process(true)
	check(await preload("res://tests/support/native_capture.gd").settle(self, renderer), "wide playback settles its new chunks")
	renderer.set_process(false)
	mirror._next_refresh_usec = Time.get_ticks_usec() + 1000000
	renderer.set_animation_time(12.01)
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"steady wide playback holds the reflection between scheduled draws")
	# Light3D rounds energy to its stored precision. Re-applying an unchanged
	# weather multiplier must leave the same reflected frame in place.
	renderer.apply_sun_radiance()
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"unchanged weather lighting preserves the scheduled reflection")
	mirror._next_refresh_usec = 0
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE,
		"wide playback can rearm the mirror after holding a frame")
	_rain_zoom_frame()

	renderer.sun_energy *= 0.85
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE,
		"new illumination refreshes a held reflection immediately")
	_rain_zoom_frame()
	mirror._next_refresh_usec = Time.get_ticks_usec() + 1000000
	zoom = float(view.size.x) / (106.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * zoom
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE,
		"a zoom during wide playback refreshes the mirror before compositing")
	var first = _rain_zoom_frame()
	mirror.playback = false
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
		"fixed-time capture can sample every requested animation pose")
	var immediate = _rain_zoom_frame()
	check(first.get_data() == immediate.get_data(), "wide playback and fixed capture agree on the first frame after zoom")

func _check_casting_mode(foliage: FoliageViewport) -> void:
	var found = 0
	for index in foliage._shadow_views:
		var caster: MultiMeshInstance3D = foliage._shadow_views[index]
		if not caster.visible: continue
		var part: Dictionary = foliage.mesh_objects.batches[index]
		found += 1
		check(part.role == "shadow" and caster.material_override == part.material and
			caster.multimesh.mesh == foliage._tree_shadow_meshes.facing_mesh(part),
			"trunks and crowns retain their shared silhouette across zooms")
	check(found > 0, "camera includes live tree casters")

func _compare_resting_crowns(foliage: FoliageViewport) -> void:
	# Change only the painting at this exact camera, leaving the external
	# shadow geometry, light cache, rain and the reflection camera in place.
	if not foliage.receiver_cache.supported: return
	var entries = foliage.chunks.values().filter(func(entry):
		return entry.node.visible and entry.compact_tree_paint)
	check(not entries.is_empty(), "the wood includes cached trees")
	renderer._process(0.0)
	RenderingServer.force_draw(false)
	var shared = foliage.viewport.get_texture().get_image()
	for entry in entries:
		check(entry.tree_paint.values().all(func(batch):
			return batch.main.mesh == foliage.receiver_cache.paint_atlas.mesh), "the camera keeps the shared crown mesh")
		foliage._set_compact_paint(entry, false)
	RenderingServer.force_draw(false)
	var detailed = foliage.viewport.get_texture().get_image()
	var error = detailed.compute_image_metrics(shared, false)
	# Image metrics are in eight-bit levels. Permit rounding by one code
	# point, never a missing pixel at the edge of a crown or a branch.
	check(error.max <= 1.0 and error.mean < 0.01, "still woodland preserves every painted edge (%s)" % error)
	for entry in entries:
		foliage._set_compact_paint(entry, true)
	RenderingServer.force_draw(false)
	check(foliage.viewport.get_texture().get_image().get_data() == shared.get_data(),
		"returning from the native quads reproduces the landscape exactly")
	renderer._process(0.0)
	RenderingServer.force_draw(false)

func _check_distant_raster(focus: Vector2) -> void:
	var foliage = renderer._foliage_pass
	# The 960px view picks the nearest half-step in native art pixels.
	var targets = Vector2i.ZERO
	var mirror_size = Vector2i.ZERO
	for pose in [Vector2i(120,2),Vector2i(175,3),Vector2i(240,4),Vector2i(300,5)]:
		var zoom = float(view.size.x) / (float(pose.x) * WorldTypes.CELL_SIZE)
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * 0.5 - focus * zoom
		renderer._process(0.0)
		check(foliage.viewport.size == foliage._art_size() / pose.y, "distant woodland matches the display at width %s" % pose.x)
		var mirror_target = foliage.water_reflection_pass.viewport.size
		if targets == Vector2i.ZERO:
			targets = foliage.viewport.size
			mirror_size = mirror_target
		check(foliage.viewport.size == targets and mirror_target == mirror_size,
			"wide zoom reuses the terrain and mirror allocations at width %s" % pose.x)
		_check_casting_mode(foliage)
	var zoom = float(view.size.x) / (200.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	var center = Vector2(view.size) * 0.5 - focus * zoom
	renderer.position = center
	renderer.set_process(true)
	check(await preload("res://tests/support/native_capture.gd").settle(self, renderer), "distant rainy woodland settles")
	renderer.set_process(false)
	check(foliage.viewport.size * 7 == foliage._art_size() * 2, "the 200-cell camera takes two samples per seven art texels")
	_check_casting_mode(foliage)
	check(foliage.water_reflection_pass._last_size == foliage._art_size(), "the mirror keeps the full art grid for its projection")
	_compare_resting_crowns(foliage)
	var original = view.get_texture().get_image().get_data()
	renderer.position = center + Vector2(17.28, -9.82)
	renderer._process(0.0)
	RenderingServer.force_draw(false)
	check(view.get_texture().get_image().get_data() != original, "panning moves the distant view")
	renderer.position = center
	renderer._process(0.0)
	RenderingServer.force_draw(false)
	check(view.get_texture().get_image().get_data() == original, "distant pan reversal restores the same terrain, shade, and reflections")
	var before_rebase = foliage._last_rect
	var shift = Vector2i(17,-19)
	renderer.set_origin(shift)
	renderer.position = center + Vector2(shift * WorldTypes.CELL_SIZE) * zoom
	renderer._process(0.0)
	check(Rect2(foliage._last_rect.position + Vector2(shift * WorldTypes.CELL_SIZE), foliage._last_rect.size) == before_rebase,
		"the widest raster stays on the same world grid through an origin shift")
	renderer.set_origin(Vector2i.ZERO)
	renderer.position = center
	renderer._process(0.0)
	var mirror = foliage.water_reflection_pass
	mirror.playback = true
	renderer._process(0.0)
	check(mirror._refresh_interval_usec == WaterReflectionPass.DISTANT_REFRESH_USEC,
		"distant playback reuses the mirror longer between poses")
	RenderingServer.force_draw(false)
	mirror._next_refresh_usec = Time.get_ticks_usec() + 1000000
	renderer._process(0.0)
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"the settled distant view holds the mirror before the next draw is due")
	# Sub-grid movement repositions the existing image. Cross a full
	# seven-cell allocation step to force a new reflection projection.
	var previous = foliage._last_rect
	renderer.position += Vector2(7 * WorldTypes.CELL_SIZE * zoom, -9.82)
	renderer._process(0.0)
	check(foliage._last_rect != previous, "pan crosses an allocation boundary")
	check(mirror.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE,
		"crossing the boundary refreshes the distant mirror immediately")
	mirror.playback = false
	zoom = float(view.size.x) / (60.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * zoom
	renderer._process(0.0)
	check(foliage.viewport.size == foliage._art_size(), "close zoom restores one raster sample per art pixel")
	_check_casting_mode(foliage)

func _check_floating_plants() -> void:
	# Open water receives a filtered batch. Rain instead draws the entire
	# visible mesh into the mirror. Exercise both with the same paintings.
	var mirror = renderer._foliage_pass.water_reflection_pass
	var before = await capture()
	var initial = mirror.viewport.get_texture().get_image()
	var plants = add_prop("lily-pad", Vector2i(41, 36), -1.0)
	plants.append_array(add_prop("submerged-rock", Vector2i(55, 36), 2.0))
	for node in plants:
		check(node.layers & WaterReflectionPass.REFLECTION_LAYER == 0, "pads and underwater stones have no shore mirror")
		node.layers |= WaterReflectionPass.REFLECTION_LAYER
	mirror.invalidate()
	var after = await capture()
	check(before.get_data() != after.get_data(), "aquatic paintings remain visible")
	check(mirror.viewport.get_texture().get_image().get_data() == initial.get_data(),
		"rain cannot reflect a pad or the lake floor")
	for node in plants: node.visible = false

func _check_shelf_motion() -> void:
	# Hold ripples and sunlight fixed while advancing only the prop clock.
	renderer.environmental_animation = true
	renderer.set_animation_time(12.0)
	renderer.scale = Vector2.ONE * 10.0
	renderer.position = Vector2(view.size) * 0.5 - Vector2(47.5,36.0) * 80.0
	add_prop("seagrass", Vector2i(45,36), 2.0)
	add_prop("submerged-rock", Vector2i(51,36), 2.0)
	var base = Vector2i(view.size * 0.5) + Vector2i(-160,80)
	var head = Rect2i(base - Vector2i(70,100), Vector2i(140,80))
	var stem = Rect2i(base - Vector2i(70,20), Vector2i(140,32))
	var stone = Rect2i(base + Vector2i(410,-100), Vector2i(140,112))
	var before = await capture()
	renderer.set_presentation_parameter("prop_motion_time", 3.0)
	var after = await capture()
	for crop in [head, stem, stone]:
		check(before.get_region(crop).get_data() == after.get_region(crop).get_data(), "submerged seagrass and stones stay anchored")
	renderer.environmental_animation = false
	renderer.set_animation_time(0.0)

func _check_rain_zoom() -> void:
	view.size = Vector2i(960,600)
	renderer.island_ground_enabled = true
	renderer.overview_enabled = false
	renderer.set_presentation_parameter("lightloom_cached_receiving", true)
	renderer.bind_world(IslandFixture.woodland_coast().world)
	renderer.set_weather("rain",0.0)
	var focus = Vector2(177,201) * WorldTypes.CELL_SIZE
	var zoom = float(view.size.x) / (76.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * zoom
	var settled = await preload("res://tests/support/native_capture.gd").settle(self,renderer)
	check(settled,"rainy woodland settles before zoom")
	if not settled: return
	var foliage = renderer._foliage_pass
	if foliage.receiver_cache.supported:
		check(foliage.chunks.values().any(func(entry):
			return entry.node.visible and entry.compact_tree_paint and entry.tree_paint.keys().any(func(tree):
				return tree.layers == (WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER))),
			"rainy woodland draws the same cached paintings in the world and mirror")
		check(foliage.chunks.values().any(func(entry): return entry.node.visible and entry.tree_paint.values().any(
			func(batch): return batch.draw_count == 0)), "offscreen rooted paintings are removed from submitted instances")
	renderer.set_process(false)
	var outer_loop = RenderingServer.render_loop_enabled
	RenderingServer.render_loop_enabled = false
	var last: Image
	for width in [60.0,61.0,63.0,72.0,75.0,95.0,97.0,112.0,147.0,95.0,60.0]:
		zoom = float(view.size.x) / (width * WorldTypes.CELL_SIZE)
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * 0.5 - focus * zoom
		renderer._process(0.0)
		var first = _rain_zoom_frame()
		last = _rain_zoom_frame()
		check(first.get_data() == last.get_data(),"puddles have this frame's mirror on first draw at width %s" % width)
		if width == 61.0 or width == 72.0: _check_tree_paint_bounds(foliage)
		if foliage.receiver_cache.supported and width in [72.0,95.0,97.0]:
			var batches = []
			var active = []
			for entry in foliage.chunks.values():
				if entry.node.visible and entry.compact_tree_paint:
					active.append(entry)
					batches.append_array(entry.tree_paint.values())
			var atlas = foliage.receiver_cache.paint_atlas
			check(not batches.is_empty() and batches.all(func(batch):
				return batch.main.mesh == atlas.mesh),
				"the world and mirror share the same paint mesh at width %s" % width)
			for entry in active:
				for instance in entry.tree_paint:
					var mat: ShaderMaterial = instance.material_override
					check(mat.shader == LightloomReceiverCache.PaintAtlas.Program and mat.get_shader_parameter("tree_art") == atlas.paint \
						and mat.get_shader_parameter("lightloom_cache_visibility") == entry.receiver_cache.visibility,
						"zoom retains the painting and the live shadow texture at width %s" % width)
			if width == 72.0 or width == 97.0:
				_check_tree_paint_receivers(foliage)
			if width == 72.0:
				_compare_resting_crowns(foliage)
			if width == 95.0:
				check(foliage._art_stride == 1.5, "the shared crown keeps the 1.5-pixel raster")
				_compare_resting_crowns(foliage)
	if foliage.receiver_cache.supported: _check_tree_paint_receivers(foliage)
	renderer.set_presentation_parameter("lightloom_cached_receiving", false)
	renderer._process(0.0)
	check(foliage.chunks.values().all(func(entry): return not entry.node.visible or not entry.compact_tree_paint),
		"uncached receiving restores the native pixel quads")
	var uncached = _rain_zoom_frame()
	renderer.water_reflections = false
	renderer._process(0.0)
	var dry_mirror = _rain_zoom_frame()
	check(dry_mirror.get_data() != last.get_data(),"the zoom sample contains actual reflections")
	check(dry_mirror.get_data() != uncached.get_data(),"the uncached mirror also reflects trees")
	_check_mirror_grid(focus)
	await _check_wide_reflection_playback(focus)
	renderer.set_presentation_parameter("lightloom_cached_receiving", true)
	await _check_distant_raster(focus)
	RenderingServer.render_loop_enabled = outer_loop
	renderer.set_process(true)
	if foliage.receiver_cache.supported:
		# On this second island crowns reach into both edges of the padded
		# raster. Compare the entire texture through the cache handoff.
		renderer.bind_world(IslandFixture.at_index(99, 3, 45.0, false).world)
		zoom = float(view.size.x) / (95.0 * WorldTypes.CELL_SIZE)
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(view.size) * 0.5 - focus * zoom
		check(await preload("res://tests/support/native_capture.gd").settle(self, renderer),
			"edge crowns settle before comparing their coverage")
		_compare_resting_crowns(foliage)

# A pan that moves the camera's crop by one complete allocation step
# must preserve the colour as well as the silhouette inside the mirror.
func _check_shore_pan(original: Image) -> void:
	var pass_view := renderer._foliage_pass
	var initial: Rect2 = pass_view._last_rect
	var home := renderer.position
	renderer.position.y += FoliageViewport.NATIVE_VIEW_STEP * renderer.scale.y
	await capture()
	var moved := pass_view.water_reflection_pass.viewport.get_texture().get_image()
	var pixels_per_unit := Vector2(original.get_size()) / initial.size
	var shift := Vector2i(((initial.position - pass_view._last_rect.position) * pixels_per_unit * Vector2(1,-1)).round())
	check(shift != Vector2i.ZERO and original.get_size() == moved.get_size(), "pan changes the mirror crop at constant resolution")
	var area := Rect2i(Vector2i.ZERO,original.get_size()).grow(-64)
	var changed := 0
	var painted := 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var source := original.get_pixel(x, y)
			painted += int(source.a > 0.0)
			var delta := source - moved.get_pixel(x + shift.x, y + shift.y)
			if maxf(maxf(absf(delta.r),absf(delta.g)),maxf(absf(delta.b),absf(delta.a))) > 2.01 / 255.0:
				changed += 1
	print("MIRROR_SHIFT ",shift," ",painted," ",changed)
	check(painted > 100 and changed == 0, "panning keeps reflected shore paint stable")
	renderer.position = home
	await capture()

# An oblique sun throws one shadow over dry ground, shallow water and a
# deeper channel. Ambient water light survives, direct glints do not.
func _check_water_shadow() -> void:
	view.size = Vector2i(1152,576)
	renderer.island_ground_enabled = false
	renderer.environmental_animation = true
	renderer.volumetric_lighting = false
	renderer.set_weather("clear",0.0)
	renderer.scale = Vector2.ONE * 4.0
	renderer.position = Vector2(view.size)*0.5 - Vector2(49,48)*32.0
	var world = fixture()
	for y in 96:
		for x in 96:
			var chunk = world.chunks[WorldData.chunk_at(Vector2i(x,y))]
			var i = y % 32 * 32 + x % 32
			var distance = x - 46 + roundi(0.75*sin(y*0.4))
			chunk.terrain[i] = WorldTypes.Tile.LAND if distance < 0 else WorldTypes.Tile.WATER
			chunk.elevation[i] = 3.0 if distance < 0 else -0.45 - 0.52*distance
	world.set_cell(37,50,5,WorldTypes.Tile.TREE)
	renderer.bind_world(world)
	renderer.sun_slope = Vector2(-5.4,-0.24)
	renderer.sun_color = Color("ffddbb")
	renderer.set_presentation_parameter("geographic_climate",true)
	renderer.set_animation_time(8.0)
	var ready = await preload("res://tests/support/native_capture.gd").settle(self,renderer)
	check(ready,"sunlit channel settles")
	if not ready: return
	var shade = await capture()
	# Real gaps between branches can leave sunlit waves within the sample.
	renderer.set_presentation_parameter("environment_debug", 1)
	var coverage = await capture()
	renderer.set_presentation_parameter("environment_debug", 0)
	renderer._foliage_pass.sun.shadow_enabled = false
	var light = await capture()
	var drop = []
	var glints = 0
	var exposed = 0
	var gaps = 0
	for start in [345,520,660]:
		var samples = []
		for x in range(start,start+40):
			# Follow the actual projected branches across the channel.
			# A fixed row can miss the crown entirely at the far bank.
			for y in range(coverage.get_height()):
				var a = light.get_pixel(x,y)
				var b = shade.get_pixel(x,y)
				var blocked: bool = coverage.get_pixel(x,y).r > 0.99
				if blocked:
					samples.append(a.get_luminance()-b.get_luminance())
				if start == 520 and a.r > 0.56:
					if blocked:
						glints += 1
						exposed += int(b.r > 0.56)
					elif coverage.get_pixel(x,y).r < 0.01 and b.r > 0.56:
						gaps += 1
		check(samples.size() >= 100, "a substantial cast shadow reaches column %d" % start)
		if samples.is_empty(): return
		samples.sort()
		drop.append(samples[samples.size()/2])
	check(drop[0] > 0.04 and drop[1] > 0.004 and drop[1] < 0.65*drop[0],"shallows retain a lighter continuation of the land shadow")
	check(drop[2] >= 0 and drop[2] < drop[1]*0.75,"the shadow attenuates with water depth")
	check(glints > 0 and exposed == 0,"a shaded wave blocks direct sunlight")
	records.append({"channel_contrast":drop,"glints_blocked":glints-exposed,"glints_in_gaps":gaps})

func _run() -> void:
	_check_scaled_shore_reach()
	_check_shadow_reach()
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(1600,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.island_ground_enabled = false
	renderer.procedural_grass = false
	renderer.scale = Vector2.ONE*4.0
	renderer.position = Vector2(view.size)*.5-Vector2(48,32)*32.0
	view.add_child(renderer)
	renderer._visuals.mesh_objects.details_enabled = false
	renderer.bind_world(fixture())
	renderer.set_animation_time(0.0)
	while not renderer.is_idle(): await process_frame
	var saved = renderer.world.snapshot()
	# With seed 99 the rock and scrub feet in these columns land on the bank lip.
	# The second boulder is set back far enough that its mirror cannot reach water.
	var props = [["clover",Vector2i(29,31)], ["mossy-rock",Vector2i(38,31)],
		["driftwood",Vector2i(47,31)], ["coastal-scrub",Vector2i(55,31)],
		["boulder",Vector2i(66,31)], ["boulder",Vector2i(61,30)]]
	for entry in props: add_prop(entry[0],entry[1])
	var underwater = add_prop("seagrass",Vector2i(47,36),2.0)
	for node in underwater:
		check(node.layers & WaterReflectionPass.REFLECTION_LAYER == 0,"submerged plants stay out of the mirror pass")
	var lit = await capture()
	lit.save_png(directory.path_join("with-reflections.png"))
	var reflected = renderer._foliage_pass.water_reflection_pass.viewport.get_texture().get_image()
	reflected.save_png(directory.path_join("reflection-pass.png"))
	# A reflection can only return light that reached the shore.
	var sun = renderer.sun_energy
	var fill = renderer.ambient_fill
	renderer.sun_energy = 0.0
	renderer.ambient_fill = 0.0
	var dark = await capture()
	var peak = 0.0
	for y in range(408, 540, 2):
		for x in range(0, view.size.x, 2):
			peak = maxf(peak, dark.get_pixel(x, y).get_luminance())
	check(peak < 0.01, "shore reflections do not emit unlit water pigment")
	renderer.sun_energy = sun
	renderer.ambient_fill = fill
	await capture()
	await _check_floating_plants()
	await _check_shore_pan(reflected)
	await _check_anchored_mirror()
	renderer.water_reflections = false
	var bare = await capture()
	bare.save_png(directory.path_join("without-reflections.png"))
	for entry in props:
		var center = renderer.position+Vector2(entry[1]*8+Vector2i(4,8))*4.0
		var changed = 0
		for y in range(408,540):
			for x in range(int(center.x)-60,int(center.x)+60):
				changed += int(lit.get_pixel(x,y) != bare.get_pixel(x,y))
		records.append({"kind":entry[0],"cell":[entry[1].x,entry[1].y],"water_pixels":changed})
		if entry[1].y < 31:
			check(changed == 0,"inland boulder reflection ends before the water")
		elif entry[0] in ["mossy-rock","coastal-scrub","boulder"]:
			check(changed > 12,"raised shoreline prop reflects into adjacent water: " + entry[0])
	# Draw the very same blades and depth with the two water-body pigments.
	for node in underwater: node.visible = false
	var pond_blades = add_prop("seagrass",Vector2i(47,36),-2.0)
	var pond = await capture()
	var shore_ink = Color(0,0,0)
	var pond_ink = Color(0,0,0)
	var blades = 0
	var foot = Vector2i(renderer.position+Vector2(Vector2i(47,36)*8+Vector2i(4,8))*4.0)
	for y in range(foot.y-52, foot.y+8):
		for x in range(foot.x-40, foot.x+40):
			var sea_pixel = bare.get_pixel(x,y)
			var pond_pixel = pond.get_pixel(x,y)
			if sea_pixel == pond_pixel: continue
			blades += 1
			shore_ink += sea_pixel
			pond_ink += pond_pixel
	check(blades > 12 and shore_ink.g > shore_ink.b and shore_ink.g > pond_ink.g,
		"shallow seagrass takes the jade shelf pigment and a deeper green in pond water")
	# Ice occludes the same signed-depth roots. Compare the exact crop
	# with the vegetation hidden, then verify the original paint thaws.
	var shelf = Rect2i(foot - Vector2i(40,52), Vector2i(80,60))
	renderer.set_presentation_parameter("weather_ice",1.0)
	var frozen = (await capture()).get_region(shelf)
	for node in pond_blades: node.visible = false
	var empty = (await capture()).get_region(shelf)
	check(frozen.get_data() == empty.get_data(), "ice covers every texel of a submerged plant")
	for node in pond_blades: node.visible = true
	renderer.set_presentation_parameter("weather_ice",0.0)
	var thawed = (await capture()).get_region(shelf)
	check(thawed.get_data() == pond.get_region(shelf).get_data(), "the original plant reappears on thaw")
	await _check_shelf_motion()
	renderer.water_reflections = true
	renderer.scale = Vector2.ONE * 10.0
	renderer.position = Vector2(view.size) * 0.5 - Vector2(48,22) * 80.0
	await capture()
	var mirror = renderer._foliage_pass.water_reflection_pass.viewport
	check(mirror.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"offscreen water does not schedule a second render")
	renderer.set_weather("rain", 0.0)
	await capture()
	check(mirror.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "rain puddles restore the mirror inland")
	renderer.set_weather("clear", 0.0)
	renderer.position = Vector2(view.size) * 0.5 - Vector2(48,32) * 80.0
	await capture()
	check(mirror.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "panning back to the shore restores the mirror")
	check(saved == renderer.world.snapshot(),"reflections never change simulation cells")
	await _check_rain_zoom()
	await _check_water_shadow()
	var report = {"failures":failures,"production_renderer":true,"submerged_reflections":false,"records":records}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("ISLAND_REFLECTION_RESULT ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(report))
	quit(0 if failures == 0 else 1)
