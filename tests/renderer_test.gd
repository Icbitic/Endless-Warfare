extends SceneTree

var failures: int = 0
var game
func _initialize() -> void:
	call_deferred("_run")
func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("RENDERER: " + message)
func settle() -> void:
	for _frame in range(600):
		await process_frame
		if game.map.renderer.is_idle():
			return
	check(false, "streaming settles within a bounded time")

func _run() -> void:
	_check_fence_depth()
	var world = WorldData.new(512, 45)
	world.generation_info = {"start": [256, 256]}
	world.set_cell(31, 31, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	world.set_cell(32, 31, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	world.set_cell(32, 31, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var copy = world.capture_region(Vector2i.ZERO)
	world.set_cell(32, 31, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WATER)
	world.set_cell(32, 31, WorldTypes.Layer.PLANT, -1)
	check(copy.get_cell(32, 31, 0) == 0 and copy.get_cell(32, 31, 5) == WorldTypes.Tile.TREE, "worker snapshot owns terrain and overlays")
	var job = ChunkMeshJob.new()
	job.coords = Vector2i.ZERO
	job.snapshot = copy
	job.visuals = TileVisuals.new()
	var terrain_atlas = job.visuals.texture.get_image()
	var surface_mask = job.visuals.terrain_surface_mask.get_image()
	var meadow_pixels = 0
	for options in job.visuals._terrain_blend_lookup.values():
		for region in options:
			for y in range(int(region.size.y)):
				for x in range(int(region.size.x)):
					var point = Vector2i(region.position) + Vector2i(x, y)
					meadow_pixels += int(surface_mask.get_pixelv(point).r > 0.99)
	check(meadow_pixels > 1000, "canonical terrain provides meadow receivers")
	job.build()
	var flattened_matches = true
	for layer in range(WorldTypes.LAYER_COUNT):
		for y in range(-1, 33):
			for x in range(-1, 33):
				flattened_matches = flattened_matches and job.cells[layer][(y + 1) * 34 + x + 1] == copy.get_cell(x, y, layer)
	check(flattened_matches, "sparse flattening preserves every layer, neighbour halo and outside-world void")
	check(job.cells[0][32 * 34 + 33] == 0, "halo includes adjacent chunk land")
	# Land along the shared edge forms a bottom shore, rather than icon fallback.
	var vertex = _shore_quad(job, Vector2i(252, 244))
	if vertex < 0:
		quit(1)
		return
	check(job.ground[Mesh.ARRAY_TEX_UV][vertex].is_equal_approx(job.visuals.terrain_region(12, Vector2i(32, 31)).position / job.visuals.texture_size), "shore corners include land in the neighboring chunk")
	var neighbor = ChunkMeshJob.new()
	neighbor.coords = Vector2i(1, 0)
	neighbor.snapshot = copy.capture_region(neighbor.coords)
	neighbor.visuals = job.visuals
	neighbor.build()
	var other_vertex = _shore_quad(neighbor, Vector2i(0, 244))
	if other_vertex < 0:
		quit(1)
		return
	check(job.ground[Mesh.ARRAY_TEX_UV][vertex + 1].is_equal_approx(neighbor.ground[Mesh.ARRAY_TEX_UV][other_vertex]), "clipped shore halves share identical UVs at a chunk seam")
	check(job.ground[Mesh.ARRAY_CUSTOM0].slice(vertex * 4, vertex * 4 + 4) == neighbor.ground[Mesh.ARRAY_CUSTOM0].slice(other_vertex * 4, other_vertex * 4 + 4), "clipped halves retain the same full animation frame bounds")
	check(job.ground[Mesh.ARRAY_CUSTOM1].slice(vertex * 4, vertex * 4 + 4) == neighbor.ground[Mesh.ARRAY_CUSTOM1].slice(other_vertex * 4, other_vertex * 4 + 4), "clipped halves retain identical world-space animation origins and phase")
	for point in job.ground[Mesh.ARRAY_VERTEX]:
		check(point.x >= 0 and point.y == 0 and point.z >= 0 and point.x <= 256 and point.z <= 256 * FoliageChunkBuilder.GROUND_SCALE, "spatial terrain quads stay inside their owning chunk")
	var source = Image.load_from_file("res://asset/Tiles.png")
	var grass_key = source.get_pixelv(TerrainBlendAtlas.GRASS_KEY)
	for mask in range(1, 16):
		var region = Rect2i(job.visuals.terrain_region(mask, Vector2i.ZERO))
		var display = terrain_atlas.get_region(region)
		check(region.size == Vector2i(16, 16) and display.get_data() == source.get_region(region).get_data(),
			"terrain %d preserves every exported pixel" % mask)
	for shape in [13, 14]:
		var cap = terrain_atlas.get_region(Rect2i(job.visuals.terrain_region(shape, Vector2i.ZERO)))
		var widths: Array[int] = []
		for y in range(16):
			var width = 0
			for x in range(16):
				width += int(cap.get_pixel(x, y) == grass_key)
			widths.append(width)
		var ordered = widths.duplicate()
		ordered.sort()
		check(widths == ordered and widths[0] < widths[7] and widths[7] < widths[9] and widths[-1] == 16,
			"both lower grassy elbows widen in graduated native-pixel steps")

	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	game.session.world = world
	game.session.world_replaced.emit(world)
	var renderer: WorldRenderer = game.map.renderer
	renderer.max_cached_chunks = 64
	await settle()
	# Invalidate a scheduled job before allowing its result to be installed.
	renderer.refresh()
	renderer._process(0)
	world.set_cell(256, 256, world.content.layer_for(WorldTypes.Tile.LAND), WorldTypes.Tile.LAND)
	await settle()
	check(renderer.rendered_tile(Vector2i(256, 256), 0) == 0, "stale jobs cannot overwrite a newer edit")
	var hits = renderer.cache_hits
	for pos in [Vector2i(256, 192), Vector2i(256, 256)]:
		game.camera.teleport_to_cell(pos)
		await settle()
	check(renderer.cache_hits > hits, "returning to nearby chunks reuses cached meshes")
	for pos in [Vector2i(32, 32), Vector2i(480, 32), Vector2i(480, 480), Vector2i(32, 480)]:
		game.camera.teleport_to_cell(pos)
		await settle()
		check(renderer._cache.size() <= 64, "cache stays bounded after long camera travel")
	for step in range(24):
		game.camera.teleport_to_cell(Vector2i(64 + (step % 4) * 128, 64 + (step % 3) * 160))
		await process_frame
		check(renderer._jobs.size() <= renderer.max_worker_jobs and renderer._ready_jobs.size() <= renderer.max_worker_jobs * 3, "rapid camera travel cannot grow worker or upload queues")
	await settle()
	check(renderer.stats().visible_missing == 0, "the final camera view finishes ahead of obsolete prefetch")
	var old_snapshot = world.snapshot()
	world.set_cell(256, 256, world.content.layer_for(WorldTypes.Tile.DIRT_ROAD), WorldTypes.Tile.DIRT_ROAD)
	game.camera.teleport_to_cell(Vector2i(256, 256))
	await settle()
	check(renderer.rendered_tile(Vector2i(256, 256), 1) == 2, "edited evicted chunk rebuilds from authoritative data")
	check(world.chunks.size() >= old_snapshot.chunks.size(), "view eviction does not discard world data")
	# Replace the world while worker jobs from the previous epoch remain in flight.
	renderer.refresh()
	renderer._process(0)
	game.session.world = WorldData.new(512, 46)
	game.session.world.generation_info = {"start": [256, 256]}
	game.session.world_replaced.emit(game.session.world)
	await settle()
	check(renderer.rendered_tile(Vector2i(256, 256), 0) == 1, "world replacement rejects old worker results")
	check(renderer.visible_plant_count() == 0, "old foliage is cleared with the world")
	game.queue_free()
	await process_frame
	print("RENDERER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _shore_quad(job: ChunkMeshJob, top_left: Vector2i) -> int:
	# Open water is merged. Locate the actual clipped shore quad by its
	# projected origin and prove that the whole chunk is covered exactly once.
	var points: PackedVector3Array = job.ground[Mesh.ARRAY_VERTEX]
	var coverage = PackedByteArray()
	coverage.resize(64 * 64)
	var seam = -1
	for i in range(0, points.size(), 4):
		var a = points[i]
		var b = points[i + 2]
		var begin = Vector2i(roundi(a.x), roundi(a.z / FoliageChunkBuilder.GROUND_SCALE))
		var end = Vector2i(roundi(b.x), roundi(b.z / FoliageChunkBuilder.GROUND_SCALE))
		if begin == top_left and end - begin == Vector2i(4, 8): seam = i
		for y in range(begin.y, end.y, 4):
			for x in range(begin.x, end.x, 4):
				coverage[(y / 4) * 64 + x / 4] += 1
	check(coverage.count(1) == coverage.size(), "merged dual grid covers the chunk including its clipped borders")
	check(seam >= 0, "clipped shore half is present at " + str(top_left))
	return seam

func _check_fence_depth() -> void:
	var world = WorldData.new(0, 45)
	var visuals = TileVisuals.new()
	for row in [-32, 0, 32]:
		world.set_cell(31, row, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
		var upper = WorldData.chunk_at(Vector2i(31, row)) - Vector2i.DOWN
		var seen = 0
		for coords in [upper, upper + Vector2i.DOWN]:
			var job = ChunkMeshJob.new()
			job.coords = coords
			job.snapshot = world.capture_region(coords)
			job.visuals = visuals
			job.build()
			if job.ground.is_empty():
				continue
			var motion: PackedFloat32Array = job.ground[Mesh.ARRAY_CUSTOM1]
			var points: PackedVector3Array = job.ground[Mesh.ARRAY_VERTEX]
			var reflected = PackedVector3Array() if job.reflections.is_empty() else job.reflections[Mesh.ARRAY_VERTEX]
			var reflection_index = 0
			for index in range(0, points.size(), 4):
				if motion[index * 4 + 3] != 6:
					continue
				seen += 1
				var foot = motion[index * 4 + 1]
				check(is_equal_approx(foot + coords.y * 256.0, row * 8.0 + 8), "a native fence card retains the absolute sprite foot")
				for corner in range(4):
					var point = points[index + corner]
					check(is_equal_approx(point.z, foot * FoliageChunkBuilder.GROUND_SCALE), "fence vertices stand upright on one depth plane")
					check(point.is_equal_approx(reflected[reflection_index + corner]), "fence reflections use the same seam anchor and height as visible wood")
				reflection_index += 4
		check(seen == 1, "a native boundary fence belongs to exactly one chunk, including negative coordinates")
		world.set_cell(31, row, WorldTypes.Layer.FENCE, -1)
