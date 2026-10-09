extends SceneTree

func _initialize():
	call_deferred("run")

func run():
	var rng = RandomNumberGenerator.new()
	rng.seed = 735312
	var profile = TerrainGenerationProfile.new()
	for _case in range(8):
		var number = rng.randi_range(1, 2147483646)
		var address = Vector2i(rng.randi_range(-4, 4), rng.randi_range(-4, 4))
		var arch = ArchipelagoAtlas.archipelago(address, number, profile)
		if arch.is_empty():
			continue
		var occupied = {}
		for island in arch.islands:
			for chunk in island.chunks:
				assert(not occupied.has(chunk), "substantial islands cannot share chunks")
				occupied[chunk] = island.domain_code
		for chunk in occupied:
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				assert(occupied.get(chunk + offset, occupied[chunk]) == occupied[chunk])
		for island in arch.islands.slice(0, 3):
			var finished = IslandGeometry.baseline(island, number, profile, arch)
			assert(finished.land_chunks.size() > 0)
			for chunk in finished.land_chunks:
				assert(ArchipelagoAtlas.reservation_at(arch, chunk) == island.domain_code)
		await process_frame
	print("WORLD_REGION_SWEEP_RESULT: PASS")
	quit()
