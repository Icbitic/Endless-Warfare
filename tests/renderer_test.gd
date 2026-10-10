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
	var old_blades = 0
	var unmasked_blades = 0
	for options in job.visuals._terrain_blend_lookup.values():
		for region in options:
			for y in range(8):
				for x in range(8):
					var point = Vector2i(region.position) + Vector2i(x, y)
					if terrain_atlas.get_pixelv(point) == Color("84ad42"):
						old_blades += 1
						unmasked_blades += int(surface_mask.get_pixelv(point).r < 0.99)
	check(old_blades > 0 and unmasked_blades == 0, "all baked bright grass blades are replaced by the meadow surface")
	job.build()
	var flattened_matches = true
	for layer in range(6):
		for y in range(-1, 33):
			for x in range(-1, 33):
				flattened_matches = flattened_matches and job.cells[layer][(y + 1) * 34 + x + 1] == copy.get_cell(x, y, layer)
	check(flattened_matches, "sparse flattening preserves every layer, neighbour halo and outside-world void")
	check(job.cells[0][32 * 34 + 33] == 0, "halo includes adjacent chunk land")
	# Land along the shared edge forms a bottom shore, rather than icon fallback.
	var vertex = (31 * 33 + 32) * 4
	check(job.ground[Mesh.ARRAY_TEX_UV][vertex].is_equal_approx(Vector2(64, 32) / job.visuals.texture_size), "shore corners include land in the neighboring chunk")
	var neighbor = ChunkMeshJob.new()
	neighbor.coords = Vector2i(1, 0)
	neighbor.snapshot = copy.capture_region(neighbor.coords)
	neighbor.visuals = job.visuals
	neighbor.build()
	var other_vertex = 31 * 33 * 4
	check(job.ground[Mesh.ARRAY_TEX_UV][vertex + 1].is_equal_approx(neighbor.ground[Mesh.ARRAY_TEX_UV][other_vertex]), "clipped shore halves share identical UVs at a chunk seam")
	check(job.ground[Mesh.ARRAY_CUSTOM0].slice(vertex * 4, vertex * 4 + 4) == neighbor.ground[Mesh.ARRAY_CUSTOM0].slice(other_vertex * 4, other_vertex * 4 + 4), "clipped halves retain the same full animation frame bounds")
	check(job.ground[Mesh.ARRAY_CUSTOM1].slice(vertex * 4, vertex * 4 + 4) == neighbor.ground[Mesh.ARRAY_CUSTOM1].slice(other_vertex * 4, other_vertex * 4 + 4), "clipped halves retain identical world-space animation origins and phase")
	check(job.ground[Mesh.ARRAY_VERTEX].size() == 4356, "dual grid covers a chunk and its clipped half-tile border")
	for point in job.ground[Mesh.ARRAY_VERTEX]:
		check(point.x >= 0 and point.y >= 0 and point.x <= 256 and point.y <= 256, "terrain quads stay inside their owning chunk")
	var corners = [Vector2(64, 24), Vector2(72, 8), Vector2(64, 8), Vector2(64, 16), Vector2(72, 0), Vector2(56, 24), Vector2(40, 32), Vector2(56, 16), Vector2(64, 0), Vector2(32, 32), Vector2(72, 24), Vector2(72, 16), Vector2(64, 32), Vector2(56, 32), Vector2(72, 32)]
	for mask in range(corners.size()):
		check(job.visuals.terrain_region(mask, Vector2i.ZERO) == Rect2(corners[mask], Vector2(8, 8)), "each shore configuration has its authored art, including diagonals and isolated land")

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
	WorldCommands.place_tile(world, Vector2i(256, 256), WorldTypes.Tile.LAND)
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
	var old_snapshot = world.snapshot()
	WorldCommands.place_tile(world, Vector2i(256, 256), WorldTypes.Tile.DIRT_ROAD)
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
