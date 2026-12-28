class_name WorldEnvironmentSampler
extends RefCounted

const GRID = 16
const SAMPLE_MARGIN = GRID * 2 # Four-point elevation interpolation stencil.

# Shared batch composition for streamed terrain, domain bathymetry and charts.
# Origin is the first sample; size counts samples, stride is in world tiles.
static func sample(origin: Vector2i, size: Vector2i, seed_value: int, profile: TerrainGenerationProfile, regions: Array, stride: int = 1, visit_landform: Callable = Callable(), cancelled: Callable = Callable()) -> Dictionary:
	var kernel = TerrainKernel.new()
	# A planning region can describe an activity without changing geography.
	# Only providers publishing a native elevation field enter composition.
	var fields = regions.filter(func(region): return region.has("elevation"))
	var sampled_at = Time.get_ticks_msec()
	var heights = kernel.seabed_grid(origin, size, seed_value, fields, stride)
	assert(heights.size() == size.x * size.y, "Native environment sampling failed")
	var timings = {"seabed":Time.get_ticks_msec()-sampled_at,"geometry":0,"fields":0,"composition":0}
	var area = Rect2i(origin, (size - Vector2i.ONE) * stride + Vector2i.ONE)
	var landforms = []
	for region in fields:
		if cancelled.is_valid() and cancelled.call(): return {"heights":heights,"landforms":landforms}
		var recipes: Array = region.get("landforms", [])
		if recipes.is_empty():
			continue
		# Coarse planning IDs select island recipes, not submerged seabed. Only
		# finished land and enclosed basins acquire exclusive composition ownership.
		var identities = PackedInt32Array()
		identities.resize(size.x * size.y)
		var records = []
		for recipe in recipes:
			if not recipe.bounds.intersects(area): continue
			if cancelled.is_valid() and cancelled.call(): return {"heights":heights,"landforms":landforms}
			var started = Time.get_ticks_msec()
			var geometry = IslandGeometry.baseline(recipe,seed_value,profile,region)
			timings.geometry += Time.get_ticks_msec()-started
			# Consume exact geography while resident, before another island can
			# evict it. Final composition retains the original recipe order.
			started = Time.get_ticks_msec()
			var prepared = visit_landform.call(recipe,region) if visit_landform.is_valid() else null
			timings.fields += Time.get_ticks_msec()-started
			started = Time.get_ticks_msec()
			var composed = kernel.compose_island_grid(origin,size,heights,identities,recipe.bounds,recipe.code,geometry.heights,geometry.ocean,stride)
			assert(not composed.is_empty(),"Native environment composition failed")
			heights = composed.heights
			identities = composed.features
			timings.composition += Time.get_ticks_msec()-started
			records.append({"recipe":recipe,"region":region,"land_cells":geometry.land_cells,"land_chunks":geometry.land_chunks,"prepared":prepared})
		for record in records:
			record.identities = identities
			landforms.append(record)
	return {"heights": heights, "landforms": landforms,"timings":timings}
