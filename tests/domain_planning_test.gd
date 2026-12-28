extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("DOMAIN_PLANNING: " + message)

func _check_coastal_corner() -> void:
	# Both cardinal neighbours of the corner have two equidistant
	# sources on the same island. A different island may own nearby water.
	var area = Rect2i(-10,-10,21,21)
	var kernel = TerrainKernel.new()
	for rival in [Vector2i(-4,0), Vector2i(-2,0), Vector2i(-1,-1)]:
		var owners = PackedInt32Array()
		owners.resize(area.get_area())
		var coast = PackedByteArray()
		coast.resize(area.get_area())
		for point in [Vector2i(1,1),Vector2i(2,0),Vector2i(2,1),Vector2i(0,2),Vector2i(1,2),rival]:
			var local: Vector2i = point - area.position
			var index = local.y * area.size.x + local.x
			owners[index] = 1 if point == rival else 2
			coast[index] = int(point != rival)
		var arch = {"chunk_origin": area.position, "chunk_size": area.size, "chunk_domains": owners}
		var distances = kernel.distance_grid(area.size,coast,DomainPartition.COAST_CHUNKS)
		var claims = DomainPartition._coastal_offers(arch,area,distances)
		if rival.x == -4:
			check(claims.get(Vector2i.ZERO) == 2, "the uncontested diagonal corner needs no regional survey")
		elif rival.x == -2:
			check(not claims.has(Vector2i.ZERO), "an equally close rival at the bound still needs the shelf plan")
		for full_shelf in [false,true]:
			var mask = PackedByteArray()
			mask.resize(owners.size())
			for i in mask.size():
				mask[i] = int(full_shelf or owners[i] != 0 or distances[i] <= DomainPartition.COAST_CHUNKS)
			var expected = kernel.partition_grid(area.size, owners, 2, mask)
			check(expected.size() == owners.size(), "coastal fixture is connected")
			for point: Vector2i in claims:
				var local = point - area.position
				check(expected[local.y * area.size.x + local.x] == claims[point], "a local claim agrees with the final grid at %s" % point)

func _run() -> void:
	_check_coastal_corner()
	Engine.max_fps = 120
	var cancelled_atlas = DomainAtlas.new(934095)
	var cancelled_service = DomainPlanningService.new(cancelled_atlas)
	var active = {"value": true, "completed": 0}
	check(cancelled_service.prepare(WorldData.chunk_at(WorldRegionPlanner.at(Vector2i.ZERO, 934095, TerrainGenerationProfile.new()).center), func(ok):
		check(not ok, "cancelled waiters receive failure exactly once")
		active.completed += 1, func(): return active.value), "cold cancellation fixture queues discovery")
	active.value = false
	cancelled_service.poll(false)
	check(active.completed == 1 and cancelled_service.pending == 0 and cancelled_service.queue.is_empty() and cancelled_service.jobs.is_empty(), "obsolete queued planning frees admission without executing geography")
	check(cancelled_service.budget.stats().queued == 0, "cancelled geography also releases resource-budget bookkeeping")
	cancelled_service.shutdown()
	var atlas = DomainAtlas.new(12345)
	var island: Dictionary = atlas.archipelago(Vector2i.ZERO).islands[0]
	var home = WorldData.chunk_at(island.center)
	var service = DomainPlanningService.new(atlas, 1)
	check(not service.prepare(home, func(_ok): check(false, "a reserved footprint cannot wait for shelf planning")), "reserved island chunks route immediately")
	check(service.queue.is_empty() and service.waiting.is_empty(), "a known island never queues speculative water work ahead of another visit")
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
	var arch = cold.archipelago(Vector2i.ZERO)
	var near = DomainPartition.coastal_claims(arch, 1, cold.seed_value, cold.profile)
	# The default home straddles an apron shared with another island. Both
	# sides of the inlet and the diagonal reach are visible at medium zoom.
	var view = WorldTypes.chunk_footprint(Rect2i(Vector2i(2976, 672) - Vector2i(170, 107), Vector2i(340, 214)))
	var shared = false
	for y in range(view.position.y - 1, view.end.y + 1):
		for x in range(view.position.x - 1, view.end.x + 1):
			var cell = Vector2i(x, y)
			if ArchipelagoAtlas.reservation_at(arch, cell): continue
			check(near.has(cell), "the default zoom sweep can resolve its water halo without the shelf survey at %s" % cell)
			shared = shared or near.get(cell, 1) != 1
	check(shared, "a local survey respects a competing reservation across the same inlet")
	var water: Array[Vector2i] = []
	for chunk in near:
		check(DomainPartition.owner_at(plan, chunk) == near[chunk], "every early coast answer matches final ownership")
		if not ArchipelagoAtlas.reservation_at(arch, chunk):
			water.append(chunk)
	check(water.size() >= 2, "the home shore extends beyond reserved land")
	if water.size() >= 2:
		var answers = []
		for chunk in [water.back(), water.front()]:
			check(cold_service.prepare(chunk, func(ok): answers.append(ok)), "unseen shore is determined on a worker")
		var begin = Time.get_ticks_msec()
		while answers.size() < 2 and Time.get_ticks_msec() - begin < 12000:
			cold_service.poll()
			await process_frame
		check(answers == [true, true] and cold_service.pending == 0, "one island releases both shoreline requests")
		check(cold.cached_partition(arch.address).is_empty() and cold_service.jobs.is_empty(), "local water requires no regional partition")
		check(cold.domain_for_chunk(water.front()) == "island:" + island.id, "the local ownership answer is retained")
	cold_service.shutdown()
	await _check_abandoned_shelf(arch)
	print("DOMAIN_PLANNING_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures, "; main_loop_frames=", frames)
	quit(0 if failures == 0 else 1)

func _check_abandoned_shelf(arch: Dictionary) -> void:
	var atlas = DomainAtlas.new(12345)
	atlas.cache_archipelago(arch.address, arch)
	var service = DomainPlanningService.new(atlas, 1)
	var water = WorldData.chunk_at(arch.center)
	while ArchipelagoAtlas.reservation_at(arch, water) or atlas.coast_candidate(arch, water):
		water.x += 1
	var live = [true, true, true]
	var replies = []
	var request = func(index):
		return service.prepare(water, func(ok): replies.append([index, ok]), func(): return live[index])
	check(request.call(0) and request.call(1), "two viewers share a deep-water survey")
	service.dispatch()
	if not service.jobs.has(arch.address):
		check(false, "the shelf worker starts")
		service.shutdown()
		return
	var job = service.jobs[arch.address]
	live[0] = false
	service._prune()
	check(not job.cancelled() and service.pending == 1, "one viewer leaving cannot cancel another viewer's job")
	live[1] = false
	service._prune()
	check(job.cancelled() and service.pending == 0, "an abandoned running shelf job stops at the next landform")
	check(request.call(2), "a return visit during cancellation queues a fresh request")
	var begin = Time.get_ticks_msec()
	while not service.jobs.is_empty() and Time.get_ticks_msec() - begin < 5000:
		service.poll(false)
		await process_frame
	check(atlas.cached_partition(arch.address).is_empty(), "a cancelled partition is never published")
	check(service.queue.size() == 1 and service.pending == 1 and replies == [[0, false], [1, false]],
		"the returning viewer keeps its request as stale work exits")
	live[2] = false
	service.poll(false)
	check(service.queue.is_empty() and service.budget.stats().queued == 0 and replies.size() == 3,
		"each cancelled request releases its admission exactly once")
	service.shutdown()
