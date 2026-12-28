class_name TerrainHabitat
extends RefCounted

# Disposable, worker-owned ground conditions for one complete land feature.
# Soil and vegetation share moisture; only boundary-connected water exposes
# plants to the coast. Enclosed pools retain their own sheltered banks.
# Geographic subregions inside a climate band. Shared with native habitat.cpp.
enum District { COMMON, FEN, RIDGE, DOWNS, GROVE, STRAND }
enum Bedrock { SANDSTONE, LIMESTONE, VOLCANIC }
const POOL_REACH = 8
var shelter = PackedFloat64Array()
var water_distance = PackedByteArray()
var coast_distance = PackedByteArray()
var pool_distance = PackedByteArray()
var moisture = PackedFloat64Array()
var marsh_islands = PackedByteArray()

func _init(context: TerrainGenerationContext):
	marsh_islands.resize(context.islands.size())
	var pool_reaches = PackedFloat32Array()
	pool_reaches.resize(context.islands.size())
	for island in context.islands:
		var pos: Vector2i = island.bounds.position
		marsh_islands[island.id] = int(WorldTypes.coordinate_hash(pos.x, pos.y, context.stage_seed(26)) % 1000 < 60)
		# A small pool must not turn most of a tiny island into a wet bank.
		pool_reaches[island.id] = clampf(sqrt(float(island.cells)) * 0.06, 2.0, POOL_REACH)
	var fields = TerrainKernel.new().soil_fields(context.size, context.land, context.ocean_water(),
		context.island_ids, pool_reaches, [context.noise(24, 28.0, 3), context.noise(25, 7.0)])
	assert(not fields.is_empty(), "Native moisture fields failed")
	water_distance = fields.water_distance
	coast_distance = fields.coast_distance
	pool_distance = fields.pool_distance
	moisture = fields.moisture
	shelter = fields.shelter
