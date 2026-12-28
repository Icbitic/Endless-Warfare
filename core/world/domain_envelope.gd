class_name DomainEnvelope
extends RefCounted

# A guaranteed shore belt, a bounded shelf influence and rounded local joins.
# Enclosed waters remain island-owned regardless of their depth.
const COASTAL_REACH_TILES = 192
const SHELF_REACH_TILES = 768
const SHELF_DEPTH = 300.0
const INLET_RADIUS_CHUNKS = COASTAL_REACH_TILES * 2 / WorldTypes.CHUNK_SIZE
const DEPTH_SMOOTHING_CHUNKS = 2

static func geography(bounds: Rect2i, seed_value: int, arches: Array, profile: TerrainGenerationProfile, cancelled: Callable = Callable()) -> Dictionary:
	# Sample the regional seabed and overlay the SAME finished island heights
	# used by streamed terrain, including submerged slopes and pool bottoms.
	var radius = DEPTH_SMOOTHING_CHUNKS
	var padded = bounds.grow(radius)
	var first = padded.position * WorldTypes.CHUNK_SIZE + Vector2i.ONE * (WorldTypes.CHUNK_SIZE / 2)
	var environment = WorldEnvironmentSampler.sample(first, padded.size, seed_value, profile, arches,
		WorldTypes.CHUNK_SIZE, Callable(), cancelled)
	if cancelled.is_valid() and cancelled.call(): return {}
	var raw: PackedFloat32Array = environment.heights
	var coast = PackedByteArray()
	coast.resize(bounds.size.x * bounds.size.y)
	for entry in environment.landforms:
		# Islets contribute physical depth but never seed an ownership belt.
		if not entry.recipe.habitable:
			continue
		for chunk in entry.land_chunks:
			if bounds.has_point(chunk):
				coast[(chunk.y - bounds.position.y) * bounds.size.x + chunk.x - bounds.position.x] = 1
	# A padded 5x5 average removes local noise without request-boundary seams.
	# Land contributes zero water depth rather than a negative depth.
	var stride = padded.size.x + 1
	var sums = PackedFloat64Array()
	sums.resize(stride * (padded.size.y + 1))
	for y in range(padded.size.y):
		var row = 0.0
		for x in range(padded.size.x):
			row += maxf(0.0, -raw[y * padded.size.x + x])
			sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row
	var result = PackedFloat32Array()
	result.resize(bounds.size.x * bounds.size.y)
	var width = radius * 2 + 1
	for y in range(bounds.size.y):
		for x in range(bounds.size.x):
			var total = sums[(y + width) * stride + x + width] - sums[y * stride + x + width] - sums[(y + width) * stride + x] + sums[y * stride + x]
			result[y * bounds.size.x + x] = total / (width * width)
	return {"coast": coast, "depths": result}

static func build(plan: Dictionary, coast: PackedByteArray, depths: PackedFloat32Array) -> void:
	var result = TerrainKernel.new().domain_envelope(plan.bounds.size, plan.owners, coast, depths,
		COASTAL_REACH_TILES, SHELF_REACH_TILES, SHELF_DEPTH, INLET_RADIUS_CHUNKS)
	assert(not result.is_empty(), "Native coastal envelope failed")
	plan.mask = result.mask
	plan.statistics = result.statistics
