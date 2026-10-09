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
	check(service.queue.size() == 1 and service.pending == TerrainService.MAX_PENDING, "same-region callers share work but each consumes admission budget")
	var overloaded = {"value": false}
	service.request(Vector2i.ZERO, func(chunk): overloaded.value = chunk == null)
	check(overloaded.value and service.pending == TerrainService.MAX_PENDING, "coalescing cannot bypass the request budget")
	service.shutdown()
	check(completed.count == TerrainService.MAX_PENDING and service.pending == 0 and service.queue.is_empty(), "shutdown resolves queued waiters and frees residency")
	service.request(Vector2i.ZERO, func(chunk): check(chunk == null, "closed services reject new requests"))
	# A recently read region must survive the next cache eviction.
	var warm = TerrainService.new(12345, TerrainGenerationProfile.new(), 1)
	for index in range(TerrainService.MAX_CACHED_REGIONS):
		var region = Vector2i(index, 0)
		warm.cache[region] = {region * 16: WorldChunkData.new()}
		warm.order.append(region)
	warm.request(Vector2i.ZERO, func(chunk): check(chunk != null, "warm reads return chunks immediately"))
	check(warm.order[-1] == Vector2i.ZERO and warm.pending == 0, "cache hits refresh recency without consuming queue capacity")
	warm.shutdown()
	print("TERRAIN_SERVICE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)
