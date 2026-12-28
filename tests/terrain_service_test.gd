extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("TERRAIN_SERVICE: " + message)

func _run() -> void:
	var service = TerrainService.new(12345, TerrainGenerationProfile.new(), 1)
	var completed = {"count": 0}
	for _index in range(TerrainService.MAX_PENDING):
		service.request(Vector2i.ZERO, func(_chunk): completed.count += 1)
	check(service.queue.size() == 1 and service.pending == TerrainService.MAX_PENDING, "same-chunk callers share work but each consumes admission budget")
	var overloaded = {"value": false}
	service.request(Vector2i.ZERO, func(chunk): overloaded.value = chunk == null)
	check(overloaded.value and service.pending == TerrainService.MAX_PENDING, "coalescing cannot bypass the request budget")
	service.shutdown()
	check(completed.count == TerrainService.MAX_PENDING and service.pending == 0 and service.queue.is_empty(), "shutdown resolves queued waiters and frees residency")
	service.request(Vector2i.ZERO, func(chunk): check(chunk == null, "closed services reject new requests"))
	# A recently read chunk must survive the next cache eviction.
	var warm = TerrainService.new(12345, TerrainGenerationProfile.new(), 1)
	for index in range(TerrainService.MAX_CACHED_CHUNKS):
		var coords = Vector2i(index, 0)
		warm.cache[coords] = WorldChunkData.new()
		warm.order.append(coords)
	warm.request(Vector2i.ZERO, func(chunk): check(chunk != null, "warm reads return chunks immediately"))
	check(warm.order[-1] == Vector2i.ZERO and warm.pending == 0, "cache hits refresh recency without consuming queue capacity")
	warm.shutdown()
	var profile = TerrainGenerationProfile.new()
	var content = ContentCatalog.built_in()
	var home: Dictionary = DomainAtlas.new(12345).candidates()[0]
	var origin = Vector2i(home.center[0], home.center[1])
	var region = OceanTerrain.generate_region(ProceduralTerrain.region_at(origin), 12345, profile, content)
	var same = true
	for offset in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.UP, Vector2i.ONE]:
		var coords = WorldData.chunk_at(origin) + offset
		if region.chunks.has(coords):
			same = same and region.chunks[coords].same_data(OceanTerrain.generate_chunk(coords, 12345, profile, content))
	check(same, "demand-sized generation exactly matches full-region terrain, seabed, basin IDs and decoration")
	# This chunk touches multiple islands' submerged margins. The margins
	# still affect depth, but only the owner needs an entire decoration pass.
	var edge = WorldData.chunk_at(origin) - Vector2i(2, 2)
	OceanTerrain.clear_cache()
	var slice = OceanTerrain.generate_area(Rect2i(edge * WorldTypes.CHUNK_SIZE, Vector2i.ONE * WorldTypes.CHUNK_SIZE), 12345, profile, content)
	check(slice.chunks[edge].same_data(region.chunks[edge]), "submerged overlaps keep exact regional data")
	check(slice.geography.landforms.size() > 1 and OceanTerrain.stats().builds == 1, "water-only overlaps skip decoration")
	# Exercise the first visible chunk and the queue behind it on cold caches.
	WorldRegions.clear_cache()
	IslandGeometry.clear_cache()
	OceanTerrain.clear_cache()
	var live = TerrainService.new(12345, profile, 2)
	var arrived = {"count": 0}
	var requested = WorldData.chunk_at(origin)
	for _index in range(3):
		live.request(requested, func(chunk):
			check(chunk != null and chunk.same_data(region.chunks[requested]), "worker result matches authoritative baseline")
			arrived.count += 1)
	var neighbours = region.chunks.keys()
	neighbours.erase(requested)
	for coords in neighbours.slice(0, 2):
		live.request(coords, func(chunk):
			check(chunk != null and chunk.same_data(region.chunks[coords]), "the next terrain worker sees complete geography")
			arrived.count += 1)
	live.dispatch()
	check(live.jobs.size() == 1 and live.jobs.has(requested) and live.queue.size() == 2, "the first terrain request primes the shared caches alone")
	var started = Time.get_ticks_msec()
	while arrived.count < 5 and Time.get_ticks_msec() - started < 15000:
		live.poll()
		await process_frame
	check(arrived.count == 5 and live.completed == 3 and live.pending == 0, "concurrent callers share one job per chunk")
	check(live.budget.peak == live.budget.capacity and live.budget.active == 0, "the remaining work uses and releases both available slots")
	# A burst after the first job shares dispatches. Each chunk must still
	# publish under its own coordinates, including late coalesced callers.
	var start = WorldData.chunk_at(ProceduralTerrain.region_rect(ProceduralTerrain.region_at(origin)).position)
	live.cache.clear()
	live.order.clear()
	var seen = {}
	for i in 6:
		var coords = start + Vector2i(i % 3, i / 3)
		live.request(coords, func(chunk):
			check(chunk != null and chunk.same_data(region.chunks[coords]), "neighbours retain independent baselines")
			seen[coords] = seen.get(coords, 0) + 1)
	live.dispatch()
	check(live.jobs.size() == 2 and live.queue.is_empty() and live.pending == 6,
		"a neighbouring burst fills both workers without waiting for a server tick per pair")
	var joined = start + Vector2i.RIGHT
	live.request(joined, func(chunk):
		check(chunk != null and chunk.same_data(region.chunks[joined]), "joining a running batch returns the requested neighbour")
		seen[joined] = seen.get(joined, 0) + 1)
	started = Time.get_ticks_msec()
	while live.pending > 0 and Time.get_ticks_msec() - started < 15000:
		live.poll()
		await process_frame
	check(seen.size() == 6 and seen.get(joined, 0) == 2 and live.completed == 9 and live.budget.active == 0,
		"all callers complete and release the generation slots")
	live.shutdown()
	print("TERRAIN_SERVICE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)
