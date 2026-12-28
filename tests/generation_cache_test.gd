extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("GENERATION_CACHE: " + message)

func _run() -> void:
	Engine.max_fps = 120
	var cache = GenerationCache.new(3, func(value): return value.size())
	for key in ["a", "b", "c"]:
		cache.get_or_build(key, func(): return PackedInt32Array([1]))
	cache.find("a")
	cache.get_or_build("d", func(): return PackedInt32Array([2]))
	check(cache.find("b") == null and cache.find("a") != null, "recent reads refresh eviction order")
	check(cache.stats().used <= 3 and cache.stats().entries == 3, "retained payload respects the budget")
	check(cache.get_or_build("large", func(): return PackedInt32Array([1, 2, 3, 4])).size() == 4 and cache.find("large") == null, "oversized results are delivered without retention")
	check(cache.get_or_build("failed", func(): return null) == null and cache.find("failed") == null, "failed builds are retryable")
	await _concurrent(cache, false)
	await _concurrent(cache, true)
	print("GENERATION_CACHE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)

func _concurrent(cache: GenerationCache, clear_during_build: bool) -> void:
	cache.clear()
	var gate = Semaphore.new()
	var jobs = []
	var results = [{"value": null}, {"value": null}]
	for box in results:
		var request = func():
			box.value = cache.get_or_build("shared", func():
				gate.wait()
				return PackedInt32Array([42]))
		# This test needs both callers running even on a two-thread pool.
		jobs.append(WorkerThreadPool.add_task(request, true))
	var started = Time.get_ticks_msec()
	while cache.stats().coalesced < 1 and Time.get_ticks_msec() - started < 3000:
		await process_frame
	check(cache.stats().builds == 1 and cache.stats().coalesced == 1, "simultaneous misses run one builder")
	if clear_during_build:
		cache.clear()
	# A failed coalescing check must not leave a second builder blocked.
	gate.post(jobs.size())
	for task in jobs:
		WorkerThreadPool.wait_for_task_completion(task)
	for box in results:
		check(box.value == PackedInt32Array([42]), "every waiter receives the completed result")
	check(cache.stats().in_flight == 0, "publication releases all in-flight state")
	if clear_during_build:
		check(cache.find("shared") == null, "a clear prevents older in-flight work from repopulating the cache")
		check(cache.get_or_build("shared", func(): return PackedInt32Array([99]))[0] == 99, "new work after a clear uses a fresh baseline")
