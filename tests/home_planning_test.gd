extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("HOME_PLANNING: " + message)

func _run() -> void:
	Engine.max_fps = 120
	var service = HomePlanningService.new(12345, TerrainGenerationProfile.new(), 1)
	var completed = {"count": 0, "result": []}
	var callback = func(result):
		check(not result.is_empty(), "a discovered page contains claimable islands")
		completed.count += 1
		completed.result = result
	var started = Time.get_ticks_msec()
	service.request(0, callback)
	service.request(0, callback)
	check(Time.get_ticks_msec() - started < 100 and completed.count == 0, "home discovery queues without blocking the gateway")
	check(service.queue.size() == 1 and service.pending == 2, "concurrent players share one page discovery")
	service.pending = HomePlanningService.MAX_PENDING
	var rejected = {"value": false}
	service.request(1, func(result): rejected.value = result == null)
	check(rejected.value, "home discovery has a bounded waiting budget")
	service.pending = 2
	var frames = 0
	while completed.count < 2 and Time.get_ticks_msec() - started < 30000:
		service.poll()
		check(service.jobs.size() <= 1, "home discovery respects the worker budget")
		frames += 1
		await process_frame
	check(completed.count == 2 and service.pending == 0, "coalesced requests complete exactly once")
	check(frames > 10, "the gateway loop keeps running while regional elevation is built")
	var seen = {}
	for candidate in completed.result:
		check(not seen.has(candidate.island), "a page does not duplicate player islands")
		seen[candidate.island] = true
	service.request(0, callback)
	check(completed.count == 3 and service.jobs.is_empty(), "cached pages return without another worker")
	service.shutdown()
	print("HOME_PLANNING_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures, "; frames=", frames)
	quit(0 if failures == 0 else 1)
