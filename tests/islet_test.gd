extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ISLET: " + message)

func _run() -> void:
	_check_shared_chunk()
	var profile = TerrainGenerationProfile.new()
	var shared = 0
	for number in [1, 42, 12345]:
		var atlas = DomainAtlas.new(number, profile)
		var arch = atlas.archipelago(Vector2i.ZERO)
		var occupied = {}
		for island in arch.islands:
			for chunk in island.chunks:
				check(not occupied.has(chunk), "substantial islands never reserve the same chunk")
				occupied[chunk] = island.domain_code
			var geometry = IslandGeometry.generate(island, number, profile, arch)
			for cell in geometry.context.shores:
				var local = Vector2i(cell % geometry.context.size, cell / geometry.context.size)
				check(local.x >= 32 and local.y >= 32 and local.x < geometry.context.size - 32 and local.y < geometry.context.size - 32,
					"complete coast deformation fits inside a natural water border without rectangular cropping")
				var point: Vector2i = island.bounds.position + local
				check(ArchipelagoAtlas.reservation_at(arch, WorldData.chunk_at(point)) == island.domain_code, "complete finished coasts fit their reservation without trimming")
		# A complete empty chunk separates even conservative major footprints.
		for chunk in occupied:
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				check(occupied.get(chunk + offset, occupied[chunk]) == occupied[chunk], "substantial islands have open water passages")
		var islet = {}
		for recipe in arch.landforms:
			if recipe.habitable:
				continue
			check(recipe.domain_code == 0 and recipe not in arch.islands, "islets are omitted from domain seeds and home candidates")
			for chunk in recipe.chunks:
				shared += int(occupied.has(chunk))
				check(ArchipelagoAtlas.reservation_at(arch, chunk) == occupied.get(chunk, 0), "islets cannot replace another island's chunk reservation")
			if islet.is_empty() or recipe.land_samples < islet.land_samples:
				islet = recipe
		check(not islet.is_empty() and ArchipelagoAtlas.recipe_for(islet.id, number) == islet, "islet terrain recipes remain recoverable")
		var geometry = IslandGeometry.generate(islet, number, profile, arch)
		check(geometry.context.land_cells > 0, "unclaimable islets retain visible terrain")
		var local_arch = arch.duplicate()
		local_arch.landforms = [islet]
		local_arch.islands = []
		var area = WorldTypes.chunk_footprint(islet.bounds)
		var envelope = DomainEnvelope.geography(area, number, [local_arch], profile)
		check(envelope.coast.get_true_bit_count() == 0, "islets never create a coastal domain belt")
		var generated = OceanTerrain.generate_region(ProceduralTerrain.region_at(islet.center), number, profile, ContentCatalog.built_in())
		var chunk: WorldChunkData = generated.chunks[WorldData.chunk_at(islet.center)]
		check(chunk.get_cell(islet.center - WorldData.chunk_at(islet.center) * 32, 0) != WorldTypes.Tile.WATER, "islets survive production region streaming")
		check(atlas.domain_for_chunk(WorldData.chunk_at(islet.center)) != "island:" + islet.id, "islets inherit an existing island or ocean domain")
		print("ISLET_SAMPLE: seed=", number, "; domains=", arch.islands.size(), "; islets=", arch.landforms.size() - arch.islands.size())
		await process_frame
	check(shared > 0, "real islet footprints may share substantial-island chunks")
	check(TerrainKernel.new().feature_grid(Vector2i.ZERO, Vector2i(1048577, 1), []).is_empty(), "terrain identity batches reject unbounded allocation")
	print("ISLET_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures, "; shared_footprints=", shared)
	quit(0 if failures == 0 else 1)

func _check_shared_chunk() -> void:
	# Two distinct landforms, one inland pool and two plants in the same signed
	# chunk. Neither assembly order may erase land, pool depth or decoration.
	var bounds = Rect2i(-32, -64, 32, 32)
	var features = PackedInt32Array()
	features.resize(1024)
	var sources = []
	for code in [1, 2]:
		var source = WorldData.new(32, code)
		var heights = PackedFloat32Array()
		heights.resize(1024)
		heights.fill(-2.0 if code == 1 else -1.0)
		var area = Rect2i(4, 4, 14, 14) if code == 1 else Rect2i(24, 24, 4, 4)
		for y in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				features[y * 32 + x] = code
				heights[y * 32 + x] = 5.0
				source.set_cell(x, y, 0, WorldTypes.Tile.LAND)
		if code == 1:
			heights[10 * 32 + 10] = -8.0
			source.set_cell(10, 10, 0, WorldTypes.Tile.WATER)
		source.set_cell(area.position.x, area.position.y, 5, WorldTypes.Tile.TREE)
		var ocean = TerrainKernel.new().ocean_grid(Vector2i.ONE * 32, TerrainKernel.new().land_mask(heights))
		source.chunks[Vector2i.ZERO].water_bodies[10 * 32 + 10] = WorldTypes.WaterBody.POND if code == 1 else WorldTypes.WaterBody.OCEAN
		sources.append({"world": source, "heights": heights, "ocean": ocean})
	features[10 * 32 + 10] = 0 # Pool not recognized by coarse planning.
	var results = []
	for order in [[0, 1], [1, 0]]:
		var heights = PackedFloat32Array()
		heights.resize(1024)
		heights.fill(-100.0)
		var identities = features.duplicate()
		for index in order:
			var composed = TerrainKernel.new().compose_island_grid(bounds.position, bounds.size, heights, identities, bounds, index + 1, sources[index].heights, sources[index].ocean)
			heights = composed.heights
			identities = composed.features
		var chunks = TerrainRegionAssembler.from_heights(bounds, heights)
		for index in order:
			TerrainRegionAssembler.copy_island(chunks, sources[index], {"bounds": bounds, "code": index + 1}, bounds, identities)
		var chunk: WorldChunkData = chunks[Vector2i(-1, -2)]
		check(chunk.get_cell(Vector2i(4, 4), 0) == WorldTypes.Tile.LAND and chunk.get_cell(Vector2i(24, 24), 0) == WorldTypes.Tile.LAND, "shared-chunk assembly preserves both coasts")
		check(chunk.get_cell(Vector2i(10, 10), 0) == WorldTypes.Tile.WATER and chunk.elevation[10 * 32 + 10] == -8.0, "an islet's water apron cannot overwrite another landform's pool")
		check(chunk.objects.size() == 2, "plants from both landforms survive shared-chunk assembly")
		results.append([chunk.snapshot(Vector2i(-1, -2)), Array(chunk.elevation)])
	check(results[0] == results[1], "shared-chunk terrain composition is independent of feature order")
