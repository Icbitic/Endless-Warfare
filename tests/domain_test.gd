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
			var footprint = OceanAtlas._chunk_footprint(island.bounds)
			for y in range(footprint.position.y, footprint.end.y):
				for x in range(footprint.position.x, footprint.end.x):
					var coords = Vector2i(x, y)
					check(not occupied.has(coords), "two islands never reserve the same 32-cell chunk")
					occupied[coords] = island.id
					check(atlas.domain_for_chunk(coords) == "island:" + island.id, "complete land footprint has one permanent island domain")
		_check_hull_domains(atlas, arch)
		var a = WorldData.chunk_at(Vector2i(8192, 8192))
		var b = WorldData.chunk_at(Vector2i(-8192, -8192))
		check(atlas.domain_for_chunk(a).begins_with("ocean:") and atlas.domain_for_chunk(b).begins_with("ocean:"), "far ocean has regular independent domains at signed addresses")
		var reverse = DomainAtlas.new(seed_value)
		var probes = [a, b, WorldData.chunk_at(arch.center), occupied.keys()[0]]
		for i in range(probes.size() - 1, -1, -1):
			check(atlas.domain_for_chunk(probes[i]) == reverse.domain_for_chunk(probes[i]), "domain plan is independent of exploration order")
	_check_hull_fixtures()
	# Large island footprints and distant signed coordinates retain the same rules.
	var large = TerrainGenerationProfile.new()
	large.ocean_island_scale = 1.0
	var large_atlas = DomainAtlas.new(42, large)
	var distant_arch = {}
	for y in range(17000, 17003):
		for x in range(-10000, -9997):
			var candidate = large_atlas.archipelago(Vector2i(x, y))
			if not candidate.is_empty():
				distant_arch = candidate
				break
		if not distant_arch.is_empty():
			break
	check(not distant_arch.is_empty(), "distant signed planning area contains an archipelago")
	for island in distant_arch.get("islands", []):
		var footprint = OceanAtlas._chunk_footprint(island.bounds)
		for coords in [footprint.position, footprint.end - Vector2i.ONE, WorldData.chunk_at(island.center)]:
			check(large_atlas.domain_for_chunk(coords) == "island:" + island.id, "large island footprint corners retain their own domain inside the hull")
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

func _check_hull_domains(atlas: DomainAtlas, arch: Dictionary):
	var plan = atlas.partition(arch.address)
	var inside = 0
	var outside = 0
	for y in range(plan.bounds.position.y, plan.bounds.end.y, 3):
		for x in range(plan.bounds.position.x, plan.bounds.end.x, 3):
			var coords = Vector2i(x, y)
			var point = Vector2(coords * 32 + Vector2i.ONE * 16 - arch.center)
			var in_hull = Geometry2D.is_point_in_polygon(point, plan.hull)
			var domain = atlas.domain_for_chunk(coords)
			if in_hull:
				inside += 1
				check(domain.begins_with("island:"), "every chunk inside an archipelago hull belongs to an island, with no tiny ocean gaps")
			else:
				outside += 1
				check(domain.begins_with("ocean:"), "ocean domains start outside the compact archipelago hull")
	check(inside > 500 and outside > 100, "hull preserves broad local waters and an exterior ocean")
	_check_connected(plan, arch.islands.size())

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

func _check_hull_fixtures():
	# Distant islands enclosing water: a local distance cap used to leave a hole.
	var arch = {"center": Vector2i.ZERO, "islands": []}
	for point in [Vector2i(-640, -640), Vector2i(640, -640), Vector2i(640, 640), Vector2i(-640, 640)]:
		arch.islands.append({"center": point, "radius": 64, "bounds": Rect2i(point - Vector2i.ONE * 64, Vector2i.ONE * 129)})
	var plan = DomainPartition.create(arch)
	for y in range(-15, 16):
		for x in range(-15, 16):
			check(DomainPartition.owner_at(plan, Vector2i(x, y)) != 0, "all enclosed interior water is island-owned even far from the individual coasts")
	check(DomainPartition.owner_at(plan, Vector2i(40, 0)) == 0, "outer island territory stops shortly beyond the hull")
	_check_connected(plan, 4)
	# Precision and topology are identical after a distant whole-chunk translation.
	var offset = Vector2i(-640000000, 384000000)
	var shifted = {"center": offset, "islands": []}
	for island in arch.islands:
		shifted.islands.append({"center": island.center + offset, "radius": island.radius,
			"bounds": Rect2i(island.bounds.position + offset, island.bounds.size)})
	var far = DomainPartition.create(shifted)
	check(plan.owners == far.owners and plan.hull == far.hull, "hull and domain ownership retain precision at distant signed coordinates")
