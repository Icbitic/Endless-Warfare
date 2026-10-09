extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("DOMAIN_PLANNING: " + message)

func _run() -> void:
	Engine.max_fps = 120
	var atlas = DomainAtlas.new(12345)
	var island: Dictionary = atlas.archipelago(Vector2i.ZERO).islands[0]
	var home = WorldData.chunk_at(island.center)
	var service = DomainPlanningService.new(atlas, 1)
	check(not service.prepare(home, func(_ok): check(false, "a reserved footprint cannot wait for shelf planning")), "reserved island chunks route immediately while their shelf plan warms")
	check(atlas.cached_partition(Vector2i.ZERO).is_empty(), "direct island ownership does not build a cold plan synchronously")
	check(atlas.domain_for_chunk(home) == "island:" + island.id, "reserved footprints have authoritative ownership before planning")
	var coords = WorldTypes.chunk_footprint(island.bounds).end + Vector2i(2, 0)
	while not DomainAtlas.reserved_domain(coords, atlas.ownership_candidates(coords)).is_empty() or not DomainAtlas.reserved_domain(coords + Vector2i.RIGHT, atlas.ownership_candidates(coords)).is_empty():
		coords += Vector2i.RIGHT
	var completed = {"count": 0}
	var callback = func(ok):
		check(ok, "queued geography request completes successfully")
		completed.count += 1
	check(service.prepare(coords, callback), "cold ownership is deferred")
	check(service.prepare(coords + Vector2i.RIGHT, callback), "concurrent requests share cold archipelago work")
	check(service.queue.size() == 1 and service.waiting.size() == 1, "one archipelago creates one queued job")
	check(completed.count == 0, "preparation does not run expensive generation synchronously")
	service.pending = DomainPlanningService.MAX_PENDING
	var rejected = {"value": false}
	check(service.prepare(coords, func(ok): rejected.value = not ok), "pending requests have a hard budget")
	check(rejected.value, "queue overload returns an explicit retryable failure")
	service.pending = 2
	var started = Time.get_ticks_msec()
	var frames = 0
	while completed.count < 2 and Time.get_ticks_msec() - started < 45000:
		service.poll()
		check(service.jobs.size() <= 1, "planning respects its worker budget")
		frames += 1
		await process_frame
	check(completed.count == 2 and service.pending == 0, "all shared waiters complete exactly once")
	check(frames > 10, "the main loop keeps running during cold geographic planning")
	check(not service.prepare(coords, callback), "cached geography needs no task or callback")
	var plan = atlas.cached_partition(Vector2i.ZERO)
	var owner = DomainPartition.owner_at(plan, coords)
	var domain = atlas.domain_for_chunk(coords)
	check(domain == "island:" + atlas.archipelago(Vector2i.ZERO).islands[owner - 1].id if owner != 0 else domain.begins_with("ocean:"), "published worker plan provides authoritative indexed ownership")
	check(completed.count == 2, "cache hits do not invoke the deferred callback")
	service.shutdown()
	# A fresh host has neither recipes nor ownership. Discovery must run on a
	# worker and release reserved land before the much larger water plan finishes.
	WorldRegions.clear_cache()
	var cold = DomainAtlas.new(12345)
	var cold_service = DomainPlanningService.new(cold, 1)
	var discovered = {"value": false}
	var queued_at = Time.get_ticks_msec()
	check(cold_service.prepare(home, func(ok): discovered.value = ok), "a fresh host defers regional discovery")
	check(Time.get_ticks_msec() - queued_at < 100, "cold recipe lookup does not generate elevation on the server loop")
	while not discovered.value and Time.get_ticks_msec() - queued_at < 12000:
		cold_service.poll()
		await process_frame
	check(discovered.value and cold_service.pending == 0, "discovery releases reserved chunks promptly")
	check(cold.cached_partition(Vector2i.ZERO).is_empty(), "land routing is available before the water partition finishes")
	check(cold.domain_for_chunk(home) == "island:" + island.id, "discovered land preserves the authoritative island identity")
	cold_service.shutdown()
	print("DOMAIN_PLANNING_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures, "; main_loop_frames=", frames)
	quit(0 if failures == 0 else 1)
