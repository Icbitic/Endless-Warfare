extends SceneTree

# Home cells for the fixed survey below, by family and composition. Two
# runs of the same executable cannot catch compiler-dependent draw order.
const HOME_CELLS = [
	[Vector2i(-1936, -400), Vector2i(-1520, -1104), Vector2i(-736, 1104), Vector2i(-880, -448)],
	[Vector2i(1168, 1872), Vector2i(-1120, 1088), Vector2i(256, -848), Vector2i(-384, 1040)],
	[Vector2i(960, 1344), Vector2i(-2624, -640), Vector2i(-592, 128), Vector2i(-144, -768)],
	[Vector2i(1344, 240), Vector2i(1296, 544), Vector2i(-1168, -288), Vector2i(-160, 144)],
]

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
			var arch = kernel.archipelago_geography(center, WorldRegionPlanner.REACH, 12345, 38101, 0.5, family, composition)
			check(arch.landforms.size() >= 40 and arch.home_count >= 5, "every geographic family/composition has useful islands")
			var again = kernel.archipelago_geography(center, WorldRegionPlanner.REACH, 12345, 38101, 0.5, family, composition)
			check(arch.elevation == again.elevation and arch.chunk_domains == again.chunk_domains and arch.field_features == again.field_features and arch.landforms == again.landforms,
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
			check(arch.islands.size() == arch.home_count, "only substantial habitable islands receive domains")
			for recipe in arch.landforms:
				check(recipe.bounds.size.x <= 961 and recipe.bounds.size.x == recipe.bounds.size.y,
					"complete islands fit bounded native/decoration batches")
				land_samples += recipe.land_samples
				largest = maxi(largest, recipe.land_samples)
				if recipe.habitable:
					check(recipe in arch.islands and recipe.domain_code > 0, "habitable islands seed one domain")
					for chunk in recipe.chunks:
						check(not occupied.has(chunk), "substantial land footprints never share a chunk")
						occupied[chunk] = recipe.domain_code
						check(ArchipelagoAtlas.reservation_at(arch, chunk) == recipe.domain_code, "indexed reservations identify their substantial island")
				else:
					check(recipe not in arch.islands and recipe.domain_code == 0, "unclaimable islets never reserve a domain")
			check(largest > 4 * float(land_samples) / arch.landforms.size(), "island sizes have a substantial hierarchy")
			for water in arch.waters:
				var height = kernel.elevation_grid(water.position, Vector2i.ONE, 12345, [arch])[0]
				check(height < 0, "basins, lagoons and crossings are real water in the elevation field")
				if water.kind == "lagoon":
					check(height > -220, "lagoon basins remain shallow inside their raised rims")
				if water.kind == "deep_crossing":
					check(height < -300, "the twin provinces have a substantial deep crossing")
			var recipe: Dictionary = arch.islands[0]
			check(recipe.center == HOME_CELLS[family][composition],
				"family %d composition %d has a stable home cell, got %s" % [family, composition, recipe.center])
			var heights = kernel.island_grid(recipe, 12345, [arch], 1.0)
			var regional = kernel.elevation_grid(recipe.bounds.position, recipe.bounds.size, 12345, [arch])
			var features = kernel.feature_grid(recipe.bounds.position, recipe.bounds.size, [arch])
			for cell in range(0, heights.size(), 31):
				var point: Vector2i = recipe.bounds.position + Vector2i(cell % recipe.bounds.size.x, cell / recipe.bounds.size.x)
				check(features[cell] == ArchipelagoAtlas.landform_at(arch, point), "sparse and batched terrain identity agree")
				if features[cell] == recipe.code:
					check(heights[cell] == regional[cell], "island heights are sampled from the shared field without independent stamps")
				else:
					check(heights[cell] <= 0, "one landform cannot sample another landform's coast")
			print("GEOGRAPHY_SAMPLE: family=", family, "; composition=", composition, "; islands=", arch.islands.size(), "; islets=", arch.landforms.size() - arch.islands.size())
			await process_frame
	check(kernel.archipelago_geography(Vector2i.ZERO, 6401, 1, 1, 0.5).is_empty()
		and kernel.archipelago_geography(Vector2i.ZERO, 6400, 1, 1, 0.1).is_empty(), "unbounded geography requests are rejected")
	print("GEOGRAPHY_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)
