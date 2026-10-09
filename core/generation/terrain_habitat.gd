class_name TerrainHabitat
extends RefCounted

# Disposable, worker-owned ground conditions for one complete land feature.
# Soil and vegetation share moisture; only boundary-connected water exposes
# plants to the coast. Enclosed pools retain their own sheltered banks.
const WATER_REACH = 10
const COAST_REACH = 12
const POOL_REACH = 8
const SHELTER_RAYS = [
	[Vector2i(-4, -4), Vector2i(-8, -8), Vector2i(-14, -14)],
	[Vector2i(0, -6), Vector2i(0, -12), Vector2i(0, -20)],
	[Vector2i(4, -4), Vector2i(8, -8), Vector2i(14, -14)],
	[Vector2i(-6, 0), Vector2i(-12, 0), Vector2i(-20, 0)],
	[Vector2i(6, 0), Vector2i(12, 0), Vector2i(20, 0)],
	[Vector2i(-4, 4), Vector2i(-8, 8), Vector2i(-14, 14)],
	[Vector2i(0, 6), Vector2i(0, 12), Vector2i(0, 20)],
	[Vector2i(4, 4), Vector2i(8, 8), Vector2i(14, 14)]]
var water_distance = PackedByteArray()
var coast_distance = PackedByteArray()
var pool_distance = PackedByteArray()
var moisture = PackedFloat64Array()
var marsh_islands = PackedByteArray()

func _init(context: TerrainGenerationContext):
	var ocean = context.ocean_water()
	var shores = _shore_seeds(context, ocean)
	coast_distance = _distance(context, shores.coast, COAST_REACH)
	pool_distance = _distance(context, shores.pools, WATER_REACH)
	water_distance.resize(context.land.size())
	water_distance.fill(255)
	marsh_islands.resize(context.islands.size())
	var pool_reaches = PackedFloat32Array()
	pool_reaches.resize(context.islands.size())
	for island in context.islands:
		var pos: Vector2i = island.bounds.position
		marsh_islands[island.id] = int(WorldTypes.coordinate_hash(pos.x, pos.y, context.stage_seed(26)) % 1000 < 60)
		# A small pool must not turn most of a tiny island into a wet bank.
		pool_reaches[island.id] = clampf(sqrt(float(island.cells)) * 0.06, 2.0, POOL_REACH)
	moisture.resize(context.land.size())
	var patches = context.noise(24, 28.0, 3)
	var detail = context.noise(25, 7.0)
	for cell in range(context.land.size()):
		if context.land[cell] == 0:
			continue
		var x = cell % context.size
		var y = cell / context.size
		# The nearest water is the nearer of the two source classes. Reusing
		# these distances avoids a third flood fill of the same island.
		var nearest = mini(coast_distance[cell], pool_distance[cell])
		water_distance[cell] = nearest if nearest <= WATER_REACH else 255
		var island = context.island_ids[cell] if not context.island_ids.is_empty() else -1
		var pool_reach = pool_reaches[island] if island >= 0 else float(POOL_REACH)
		var pool_bank = 1.0 - smoothstep(0.0, pool_reach, float(pool_distance[cell]))
		var coast_bank = 1.0 - smoothstep(0.0, 6.0, float(coast_distance[cell]))
		var shelter = _shelter(Vector2i(x, y), context, ocean) if coast_bank > 0.0 else 0.0
		# Freshwater holds wet soil in connected banks. Ocean-facing ground dries
		# out; only land-enclosed inlets retain comparable moisture. The broad
		# field also leaves occasional damp pockets away from any shoreline.
		moisture[cell] = patches.get_noise_2d(x, y) + detail.get_noise_2d(x, y) * 0.08
		moisture[cell] += pool_bank * 0.45 + coast_bank * lerpf(-0.18, 0.32, shelter)

static func _shelter(pos: Vector2i, context: TerrainGenerationContext, ocean: PackedByteArray) -> float:
	# Probe beyond the immediate bank. A straight coast has roughly half open
	# water; a recessed bay has land around more of its horizon. Pools do not
	# count as ocean exposure. Rays stop on land rather than seeing through it.
	var exposed = 0
	for ray in SHELTER_RAYS:
		for offset in ray:
			var sample: Vector2i = pos + offset
			if sample.x < 0 or sample.y < 0 or sample.x >= context.size or sample.y >= context.size:
				exposed += 1
				continue
			var cell = sample.y * context.size + sample.x
			if context.land[cell] != 0:
				break
			exposed += ocean[cell]
	return clampf((0.375 - exposed / 24.0) / 0.25, 0.0, 1.0)

static func _shore_seeds(context: TerrainGenerationContext, ocean: PackedByteArray) -> Dictionary:
	var coast = PackedInt32Array()
	var pools = PackedInt32Array()
	var offsets = PackedInt32Array([-1, 1, -context.size, context.size])
	for y in range(1, context.size - 1):
		for x in range(1, context.size - 1):
			var cell = y * context.size + x
			if context.land[cell] == 0:
				continue
			var coastal = false
			var freshwater = false
			for offset in offsets:
				if context.land[cell + offset] == 0:
					coastal = coastal or ocean[cell + offset] != 0
					freshwater = freshwater or ocean[cell + offset] == 0
			if coastal:
				coast.append(cell)
			if freshwater:
				pools.append(cell)
	return {"coast": coast, "pools": pools}

static func _distance(context: TerrainGenerationContext, seeds: PackedInt32Array, reach: int) -> PackedByteArray:
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var queue = seeds.duplicate()
	for cell in seeds:
		distance[cell] = 0
	var offsets = PackedInt32Array([-1, 1, -context.size, context.size])
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= reach:
			continue
		for offset in offsets:
			var next = cell + offset
			# Landscape generation guarantees an outside water ring. Propagation
			# stays on land, so neither array edges nor pools can become shortcuts.
			if context.land[next] != 0 and distance[next] == 255:
				distance[next] = distance[cell] + 1
				queue.append(next)
	return distance

func vegetation_weights(cell: int, ground: int) -> Vector2:
	var damp = smoothstep(-0.25, 0.3, moisture[cell])
	var coastal = 1.0 - smoothstep(1.0, 9.0, float(coast_distance[cell]))
	var firmness = smoothstep(0.5, 6.0, float(water_distance[cell]))
	if ground == WorldTypes.Tile.MUD:
		var saturated = smoothstep(0.22, 0.65, moisture[cell])
		var trees = lerpf(0.10, 0.42, firmness) * lerpf(1.0, 0.35, saturated) * (1.0 - coastal * 0.94)
		var bushes = lerpf(0.25, 0.95, firmness) * lerpf(1.0, 0.45, saturated) * (1.0 - coastal * 0.85)
		# Ordinary tree sprites represent dry-ground woodland, not mangroves.
		# Exposed wet margins remain open without inventing wetland species.
		if water_distance[cell] <= 1:
			trees = 0.0
		return Vector2(trees, bushes)
	return Vector2(lerpf(0.65, 1.12, damp) * lerpf(0.4, 1.0, firmness) * (1.0 - coastal * 0.85),
		lerpf(0.65, 1.25, damp) * (1.0 - coastal * 0.6))
