extends SceneTree

var failures = 0
func _initialize():
	call_deferred("_run")
func check(value: bool, message: String):
	if not value:
		failures += 1
		push_error("DOMAIN: " + message)

func _run():
	var spiral = {}
	for index in range(81):
		var address = DomainAtlas._spiral_address(index)
		check(not spiral.has(address), "home planning spiral never revisits an address")
		spiral[address] = true
	check(spiral.size() == 81 and spiral.has(Vector2i(-4, -4)) and spiral.has(Vector2i(4, 4)), "home planning visits complete concentric areas")
	var planner = DomainAtlas.new(12345)
	var first_page = planner.candidate_page(0)
	var second_page = planner.candidate_page(1)
	var combined = []
	for index in range(DomainAtlas.HOME_PAGE_SIZE * 2):
		combined.append_array(planner.candidate_region(index))
	check(combined == first_page + second_page, "incremental home discovery preserves claim order across a page boundary")
	check(planner.candidate_region(-1).is_empty() and planner.candidate_region(DomainAtlas.HOME_REGION_COUNT).is_empty(),
		"region cursors never wrap around to an allocated island")
	var home_ids = {}
	for home in first_page:
		home_ids[home.island] = true
	for home in second_page:
		check(not home_ids.has(home.island), "bounded home planning pages never overlap")
	check(not first_page.is_empty() and not second_page.is_empty(), "home planning expands into further archipelagos")
	for seed_value in [1, 42, 12345]:
		var atlas = DomainAtlas.new(seed_value)
		var arch = atlas.archipelago(Vector2i.ZERO)
		var occupied = {}
		for island in arch.islands:
			for coords in island.chunks:
				check(not occupied.has(coords), "two islands never reserve the same 32-cell chunk")
				occupied[coords] = island.id
				check(atlas.domain_for_chunk(coords) == "island:" + island.id, "actual coast footprint has one permanent island domain")

		_check_envelope_domains(atlas, arch)
		var a = WorldData.chunk_at(arch.center + Vector2i(DomainAtlas.OWNERSHIP_REACH + 64, 0))
		var b = WorldData.chunk_at(arch.center - Vector2i(DomainAtlas.OWNERSHIP_REACH + 64, 0))
		check(atlas.domain_for_chunk(a).begins_with("ocean:") and atlas.domain_for_chunk(b).begins_with("ocean:"), "far ocean has regular independent domains at signed addresses")
		var reverse = DomainAtlas.new(seed_value)
		var probes = [a, b, WorldData.chunk_at(arch.center), occupied.keys()[0]]
		for i in range(probes.size() - 1, -1, -1):
			check(atlas.domain_for_chunk(probes[i]) == reverse.domain_for_chunk(probes[i]), "domain plan is independent of exploration order")
	_check_envelope_fixtures()
	_check_coastal_distance()
	_check_depth_envelopes()
	# Large island footprints and distant signed coordinates retain the same rules.
	var large = TerrainGenerationProfile.new()
	large.ocean_island_scale = 1.0
	var large_atlas = DomainAtlas.new(42, large)
	var distant_arch = {}
	check(large_atlas.archipelago(Vector2i(-10000,17000)).is_empty(), "outside the finite latitude band is no island planning area")
	for y in range(-2, 1):
		for x in range(-10000, -9997):
			var candidate = large_atlas.archipelago(Vector2i(x, y))
			if not candidate.is_empty():
				distant_arch = candidate
				break
		if not distant_arch.is_empty():
			break
	check(not distant_arch.is_empty(), "distant signed planning area contains an archipelago")
	if distant_arch.is_empty():
		quit(1)
		return
	for island in distant_arch.get("islands", []):
		for coords in [island.chunks[0], island.chunks.back(), WorldData.chunk_at(island.center)]:
			check(large_atlas.domain_for_chunk(coords) == "island:" + island.id, "large island coast reservations retain their own domain")

	_check_connected(large_atlas.partition(distant_arch.address), distant_arch.islands.size())
	_check_no_ocean_holes(large_atlas.partition(distant_arch.address))
	var small = TerrainGenerationProfile.new()
	small.ocean_island_scale = 0.25
	small.ocean_coast_complexity = 0.0
	var small_atlas = DomainAtlas.new(42, small)
	_check_envelope_domains(small_atlas, small_atlas.archipelago(Vector2i.ZERO))
	# Native depth sampling must remain identical across batch boundaries.
	var kernel = TerrainKernel.new()
	for origin in [Vector2i(-33, -17), Vector2i(-750000000, 314159264)]:
		var full = kernel.seabed_grid(origin, Vector2i(64, 32), 12345, [])
		var half = kernel.seabed_grid(origin + Vector2i(32, 0), Vector2i(32, 32), 12345, [])
		for y in range(32):
			for x in range(32):
				check(full[y * 64 + x + 32] == half[y * 32 + x], "native batches share one global depth field")
	print("DOMAIN_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)

func _check_envelope_domains(atlas: DomainAtlas, arch: Dictionary):
	var plan = atlas.partition(arch.address)
	var inside = 0
	var outside = 0
	for code in plan.owners:
		check(code >= 0 and code <= arch.islands.size(), "every chunk has one valid geographic owner")
	check(plan.statistics.retained_chunks == plan.owners.size() - plan.owners.count(0), "partition statistics match the actual envelope")
	check(plan.statistics.shelf_chunks > 0, "real shallow shelves extend island waters beyond the shore belt")
	for y in range(plan.bounds.position.y, plan.bounds.end.y, 3):
		for x in range(plan.bounds.position.x, plan.bounds.end.x, 3):
			var coords = Vector2i(x, y)
			var owner = DomainPartition.owner_at(plan, coords)
			var domain = atlas.domain_for_chunk(coords)
			if owner != 0:
				inside += 1
				check(domain == "island:" + arch.islands[owner - 1].id, "routing uses the depth-guided island territory")
			else:
				outside += 1
				check(domain.begins_with("ocean:"), "ocean routing follows the refined shelf edge")
	check(inside > 500 and outside > 100, "envelope preserves broad local waters and an exterior ocean")
	_check_connected(plan, arch.islands.size())
	_check_no_ocean_holes(plan)

func _check_no_ocean_holes(plan: Dictionary):
	var size: Vector2i = plan.bounds.size
	var owners: PackedInt32Array = plan.owners
	var visited = PackedByteArray()
	visited.resize(owners.size())
	var queue = PackedInt32Array([0])
	visited[0] = 1
	var head = 0
	while head < queue.size():
		var index = queue[head]
		head += 1
		var point = Vector2i(index % size.x, index / size.x)
		for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var next = point + step
			if next.x < 0 or next.y < 0 or next.x >= size.x or next.y >= size.y:
				continue
			var cell = next.y * size.x + next.x
			if owners[cell] == 0 and visited[cell] == 0:
				visited[cell] = 1
				queue.append(cell)
	check(queue.size() == owners.count(0), "every ocean chunk connects to the exterior, with no enclosed ocean holes")

func _check_connected(plan: Dictionary, islands: int):
	var size: Vector2i = plan.bounds.size
	var owners: PackedInt32Array = plan.owners
	var visited = PackedByteArray()
	visited.resize(owners.size())
	var components = PackedInt32Array()
	components.resize(islands + 1)
	var queue = PackedInt32Array()
	queue.resize(owners.size())
	for start in range(owners.size()):
		if owners[start] == 0 or visited[start] != 0:
			continue
		var owner = owners[start]
		components[owner] += 1
		var head = 0
		var tail = 1
		queue[0] = start
		visited[start] = 1
		while head < tail:
			var index = queue[head]
			head += 1
			var x = index % size.x
			for neighbor in [index - size.x, index - 1, index + 1, index + size.x]:
				if neighbor < 0 or neighbor >= owners.size() or (neighbor == index - 1 and x == 0) or (neighbor == index + 1 and x == size.x - 1):
					continue
				if owners[neighbor] == owner and visited[neighbor] == 0:
					visited[neighbor] = 1
					queue[tail] = neighbor
					tail += 1
	for code in range(1, islands + 1):
		check(components[code] == 1, "each island domain is connected, with no isolated water chips")

func _check_envelope_fixtures():
	# A ring with a narrow opening encloses water much farther than the coastal
	# belt. Closing must retain that water rather than creating an ocean hole.
	var arch = {"center": Vector2i.ZERO, "islands": []}
	for index in range(1, 16):
		var point = Vector2i((Vector2.from_angle(index * TAU / 16.0) * 640).round())
		arch.islands.append({"center": point, "radius": 32, "bounds": Rect2i(point - Vector2i.ONE * 32, Vector2i.ONE * 65)})
	var plan = _fixture_partition(arch)
	for y in range(-10, 11):
		for x in range(-10, 11):
			check(DomainPartition.owner_at(plan, Vector2i(x, y)) != 0, "sheltered interior water remains island-owned beyond the coastal belt")
	check(DomainPartition.owner_at(plan, Vector2i(40, 0)) == 0, "open-ocean territory stops shortly beyond exposed coasts")
	_check_connected(plan, arch.islands.size())
	_check_no_ocean_holes(plan)
	# Precision and topology are identical after a distant whole-chunk translation.
	var offset = Vector2i(-640000000, 384000000)
	var shifted = {"center": offset, "islands": []}
	for island in arch.islands:
		shifted.islands.append({"center": island.center + offset, "radius": island.radius,
			"bounds": Rect2i(island.bounds.position + offset, island.bounds.size)})
	var far = _fixture_partition(shifted)
	check(plan.owners == far.owners, "a translated coastal plan retains precision at distant signed coordinates")
	# An isolated deep-water outlier gets a compact coastal territory.
	var sparse = {"center": Vector2i.ZERO, "islands": []}
	for point in [Vector2i(-128, -128), Vector2i(128, -128), Vector2i(128, 128), Vector2i(-128, 128), Vector2i.ZERO, Vector2i(1280, 0)]:
		sparse.islands.append({"center": point, "radius": 32, "bounds": Rect2i(point - Vector2i.ONE * 32, Vector2i.ONE * 65)})
	var compact = _fixture_partition(sparse)
	check(compact.owners.count(6) < 150, "isolated deep-water island keeps a compact coastal domain")
	check(DomainPartition.owner_at(compact, Vector2i(40, 0)) == 6 and DomainPartition.owner_at(compact, Vector2i(47, 0)) == 0, "outer island retains its core without a distant ocean wedge")
	_check_connected(compact, sparse.islands.size())
	_check_no_ocean_holes(compact)

func _fixture_partition(arch: Dictionary, depth: float = 1000.0) -> Dictionary:
	for island in arch.islands:
		island.chunks = []
		var footprint = WorldTypes.chunk_footprint(island.bounds)
		for y in range(footprint.position.y, footprint.end.y):
			for x in range(footprint.position.x, footprint.end.x):
				island.chunks.append(Vector2i(x, y))
	var plan = DomainPartition._plan(arch)
	# Fixed fixture coasts and depths isolate topology from global geography.
	var coast = PackedByteArray()
	coast.resize(plan.owners.size())
	for island in arch.islands:
		var point = WorldData.chunk_at(island.center) - plan.bounds.position
		coast[point.y * plan.bounds.size.x + point.x] = 1
	var depths = PackedFloat32Array()
	depths.resize(plan.owners.size())
	depths.fill(depth)
	DomainEnvelope.build(plan, coast, depths)
	DomainPartition._assign(plan)
	return plan

func _check_coastal_distance():
	var arch = {"center": Vector2i.ZERO, "islands": []}
	for point in [Vector2i.ZERO, Vector2i(256, 128)]:
		arch.islands.append({"center": point, "bounds": Rect2i(point, Vector2i.ONE)})
	var plan = _fixture_partition(arch)
	# Manhattan distances tie here (6 and 6), but squared straight-line distances
	# are 26 and 18. The second island wins despite its later seed order.
	check(DomainPartition.owner_at(plan, Vector2i(5, 1)) == 2, "ownership follows straight-line proximity instead of Manhattan ties")
	for code in range(1, 3):
		check(DomainPartition.owner_at(plan, WorldData.chunk_at(arch.islands[code - 1].center)) == code, "water competition preserves every reserved island chunk")
	_check_connected(plan, 2)
	_check_no_ocean_holes(plan)

func _check_depth_envelopes():
	var single = {"center": Vector2i.ZERO, "islands": [{"center": Vector2i.ZERO, "bounds": Rect2i(Vector2i.ZERO, Vector2i.ONE)}]}
	var deep = _fixture_partition(single, 1000.0)
	var shelf = _fixture_partition(single, 60.0)
	check(DomainPartition.owner_at(deep, Vector2i(6, 0)) == 1, "deep ocean cannot remove the guaranteed coastal belt")
	check(DomainPartition.owner_at(deep, Vector2i(7, 0)) == 0, "deep ocean does not receive a shelf extension")
	check(DomainPartition.owner_at(shelf, Vector2i(22, 0)) == 1, "shallow shelves extend waters beyond the coastal belt")
	check(DomainPartition.owner_at(shelf, Vector2i(30, 0)) == 0, "an arbitrarily long shallow ridge cannot extend ownership indefinitely")
	var detached = DomainPartition._plan(single)
	var shore = PackedByteArray()
	shore.resize(detached.owners.size())
	shore[-detached.bounds.position.y * detached.bounds.size.x - detached.bounds.position.x] = 1
	var depths = PackedFloat32Array()
	depths.resize(detached.owners.size())
	depths.fill(1000.0)
	var shoal = Vector2i(23, 0) - detached.bounds.position
	depths[shoal.y * detached.bounds.size.x + shoal.x] = 0.0
	DomainEnvelope.build(detached, shore, depths)
	DomainPartition._assign(detached)
	check(DomainPartition.owner_at(detached, Vector2i(23, 0)) == 0, "a detached shallow patch remains far ocean instead of an island-free territory")
	var pair = {"center": Vector2i.ZERO, "islands": []}
	for point in [Vector2i(-640, 0), Vector2i(640, 0)]:
		pair.islands.append({"center": point, "bounds": Rect2i(point, Vector2i.ONE)})
	var separated = _fixture_partition(pair, 1000.0)
	var joined = _fixture_partition(pair, 60.0)
	check(DomainPartition.owner_at(separated, Vector2i.ZERO) == 0, "broad deep-water channels remain far ocean")
	check(DomainPartition.owner_at(joined, Vector2i.ZERO) != 0, "shared shallow shelves connect local island waters")
	for plan in [separated, joined]:
		_check_connected(plan, 2)
		_check_no_ocean_holes(plan)
	# These gaps are smaller than the old global smoothing diameter. Their
	# island belts are separate, so smoothing must not bridge the deep water.
	var outliers = {"center": Vector2i.ZERO, "islands": []}
	for point in [Vector2i.ZERO, Vector2i(768, 0), Vector2i(1536, 0)]:
		outliers.islands.append({"center": point, "bounds": Rect2i(point, Vector2i.ONE)})
	var detached_coasts = _fixture_partition(outliers, 1000.0)
	check(detached_coasts.statistics.coastal_groups == 3, "outlying island domains need not touch the main shelf or one another")
	for point in [Vector2i(12, 0), Vector2i(36, 0)]:
		check(DomainPartition.owner_at(detached_coasts, point) == 0, "component smoothing never manufactures a corridor across a deep-water gap")
	_check_connected(detached_coasts, 3)
	_check_no_ocean_holes(detached_coasts)
	var shared_shelf = _fixture_partition(outliers, 60.0)
	check(shared_shelf.statistics.coastal_groups == 1, "islands can still share continuous local waters when a real shallow shelf connects them")
	# Smoothing is globally aligned and must not change with request size.
	for base in [Vector2i(-19, -103), Vector2i(-23000000, 9800000)]:
		var full: PackedFloat32Array = DomainEnvelope.geography(Rect2i(base, Vector2i(16, 8)), 12345, [], TerrainGenerationProfile.new()).depths
		var half: PackedFloat32Array = DomainEnvelope.geography(Rect2i(base + Vector2i(8, 0), Vector2i(8, 8)), 12345, [], TerrainGenerationProfile.new()).depths
		for y in range(8):
			for x in range(8):
				check(full[y * 16 + x + 8] == half[y * 8 + x], "smoothed shelf depths agree across chunk query boundaries")
