extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("GEOGRAPHY: " + message)

func _run() -> void:
	var kernel = TerrainKernel.new()
	var fingerprints = {}
	for family in range(4):
		for composition in range(4):
			var center = Vector2i(-317, 251)
			var arch = kernel.archipelago_geography(center, OceanAtlas.REACH, 12345, 38101, 0.5, family, composition)
			check(arch.islands.size() >= 40 and arch.home_count >= 5, "every geographic family/composition has useful islands")
			var again = kernel.archipelago_geography(center, OceanAtlas.REACH, 12345, 38101, 0.5, family, composition)
			check(arch.elevation == again.elevation and arch.chunk_owners == again.chunk_owners and arch.islands == again.islands,
				"signed fields and island identities are reproducible")
			var hasher = HashingContext.new()
			hasher.start(HashingContext.HASH_SHA256)
			hasher.update(arch.elevation.to_byte_array())
			var digest = hasher.finish().hex_encode()
			check(not fingerprints.has(digest), "geographic families/compositions produce distinct actual landscapes")
			fingerprints[digest] = true
			var occupied = {}
			var land_samples = 0
			var largest = 0
			for recipe in arch.islands:
				check(recipe.bounds.size.x <= 961 and recipe.bounds.size.x == recipe.bounds.size.y,
					"complete islands fit bounded native/decoration batches")
				land_samples += recipe.land_samples
				largest = maxi(largest, recipe.land_samples)
				for chunk in recipe.chunks:
					check(not occupied.has(chunk), "actual land footprints never share a chunk")
					occupied[chunk] = recipe.code
					check(OceanAtlas.reservation_at(arch, chunk) == recipe.code, "indexed reservations identify their island")
			check(largest > 4 * float(land_samples) / arch.islands.size(), "island sizes have a substantial hierarchy")
			for water in arch.waters:
				var height = kernel.elevation_grid(water.position, Vector2i.ONE, 12345, [arch])[0]
				check(height < 0, "basins, lagoons and crossings are real water in the elevation field")
				if water.kind == "lagoon":
					check(height > -220, "lagoon basins remain shallow inside their raised rims")
				if water.kind == "deep_crossing":
					check(height < -300, "the twin provinces have a substantial deep crossing")
			var recipe: Dictionary = arch.islands[0]
			var heights = kernel.island_grid(recipe, 12345, [arch], 1.0)
			var regional = kernel.elevation_grid(recipe.bounds.position, recipe.bounds.size, 12345, [arch])
			for cell in range(0, heights.size(), 31):
				var point: Vector2i = recipe.bounds.position + Vector2i(cell % recipe.bounds.size.x, cell / recipe.bounds.size.x)
				if OceanAtlas.reservation_at(arch, WorldData.chunk_at(point)) == recipe.code:
					check(heights[cell] == regional[cell], "island heights are sampled from the shared field without independent stamps")
				else:
					check(heights[cell] <= 0, "a feature cannot introduce land outside its own reservation")
			print("GEOGRAPHY_SAMPLE: family=", family, "; composition=", composition, "; islands=", arch.islands.size(), "; homes=", arch.home_count)
			await process_frame
	check(kernel.archipelago_geography(Vector2i.ZERO, 6401, 1, 1, 0.5).is_empty()
		and kernel.archipelago_geography(Vector2i.ZERO, 6400, 1, 1, 0.1).is_empty(), "unbounded geography requests are rejected")
	print("GEOGRAPHY_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)
