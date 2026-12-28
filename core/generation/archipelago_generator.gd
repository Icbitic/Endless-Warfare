class_name ArchipelagoGenerator
extends RefCounted

const FAMILIES = ["drowned_highlands", "volcanic_arc", "skerry_labyrinth", "lagoon_province"]
const COMPOSITIONS = ["inner_sea", "twin_realms", "fading_frontier", "branching"]

# A regional provider owns geology and recipes, never placement or caching.
static func generate(plan: WorldRegionPlan, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var identity = Vector2i(WorldTypes.floor_div(WorldGeography.wrap_x(plan.address.x*WorldRegionPlanner.CELL_SPAN),WorldRegionPlanner.CELL_SPAN),plan.address.y)
	var rng = GenerationSeed.random_for(seed_value, identity, "regional-geography-v3")
	rng.randi_range(0, 2147483647) # Recipe draws follow the regional field seed.
	var land_seed = plan.seed_value
	var geography = TerrainKernel.new().archipelago_geography(plan.center, WorldRegionPlanner.REACH, seed_value, land_seed,
		profile.ocean_island_scale, -1, -1, profile.ocean_coast_complexity)
	assert(not geography.is_empty() and not geography.islands.is_empty(), "Regional geography must contain complete islands")
	var id = plan.id
	var arch = {"id": id, "address": plan.address, "center": plan.center, "reach": WorldRegionPlanner.REACH, "seed": land_seed,
		"bounds": plan.bounds, "kind": plan.kind,
		"field_origin": geography.field_origin, "field_size": geography.field_size, "elevation": geography.elevation,
		"field_features": geography.field_features,
		"chunk_origin": geography.chunk_origin, "chunk_size": geography.chunk_size, "chunk_domains": geography.chunk_domains,
		"family": FAMILIES[geography.family], "composition": COMPOSITIONS[geography.composition],
		"groups": [], "ridges": [], "landforms": [], "islands": [], "waters": geography.waters, "raw_components": geography.raw_components,
		"minimum_passage": geography.minimum_passage, "rejected_spacing": geography.rejected_spacing}
	for source in geography.groups:
		var group = {"id": "%s/g%d" % [id, arch.groups.size()], "center": source.center, "islands": []}
		arch.groups.append(group)
		arch.ridges.append(source.ridge)
	for source in geography.landforms:
		var index = arch.landforms.size()
		var group: Dictionary = arch.groups[0]
		for candidate in arch.groups:
			if Vector2i(candidate.center - source.center).length_squared() < Vector2i(group.center - source.center).length_squared():
				group = candidate
		var island = source.duplicate()
		island.merge({"id": "%s/%d" % [id, index], "archipelago": id, "address": plan.address,
			"seed": rng.randi_range(0, 2147483647), "angle": 0.0, "group": group.id})
		arch.landforms.append(island)
		if island.habitable:
			arch.islands.append(island)
		group.islands.append(island.id)
	arch.groups = arch.groups.filter(func(group): return not group.islands.is_empty())
	var home_group: String = arch.islands[0].group
	arch.groups.sort_custom(func(a, b): return a.id == home_group and b.id != home_group)
	return arch
