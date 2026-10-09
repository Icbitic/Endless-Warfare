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
		for y in range(-3200, 3201, 512):
			for x in range(-3200, 3201, 512):
				if Vector2(x, y).length() < 3500:
					check(atlas.domain_for_chunk(WorldData.chunk_at(arch.center + Vector2i(x, y))).begins_with("island:"), "water within an archipelago belongs to a nearby island")
		var a = WorldData.chunk_at(Vector2i(8192, 8192))
		var b = WorldData.chunk_at(Vector2i(-8192, -8192))
		check(atlas.domain_for_chunk(a).begins_with("ocean:") and atlas.domain_for_chunk(b).begins_with("ocean:"), "far ocean has regular independent domains at signed addresses")
		var reverse = DomainAtlas.new(seed_value)
		var probes = [a, b, WorldData.chunk_at(arch.center), occupied.keys()[0]]
		for i in range(probes.size() - 1, -1, -1):
			check(atlas.domain_for_chunk(probes[i]) == reverse.domain_for_chunk(probes[i]), "domain plan is independent of exploration order")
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
