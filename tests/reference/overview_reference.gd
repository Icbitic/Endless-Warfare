extends RefCounted

const STRIDE = OverviewLandscape.STRIDE
const GRID = OverviewLandscape.GRID
const OBJECTS = OverviewLandscape.OBJECTS
const GROUND = OverviewLandscape.GROUND
const GROUND_NORMAL = OverviewLandscape.GROUND_NORMAL
const CHANNELS = OverviewLandscape.CHANNELS
const TREE_SCALE = OverviewLandscape.TREE_SCALE

# Fraction of the maximum seasonal tint for each IslandGround.Kind.
const RESPONSE = [1.0,1.12,.54,.23,.48,0,0,.48,.48,0,0,0,0,0,0,0,.21,.87,.48,0,0,0,0,0,0]

# Retained as an exact colour/shape oracle for the native bulk implementation.
static func stand_proxy(context: TerrainGenerationContext, heights: PackedFloat32Array, seed_value: int) -> Dictionary:
	# At continental scale, unloaded islands use the SAME woodland density
	# field instead of generating every tree, ruin and floor to draw subpixels.
	# Loaded/cached islands retain their actual planting and structural masks.
	var result: Dictionary = {}
	var woodland = WoodlandDistribution.new(context)
	var moisture = context.noise(24, 28.0, 3)
	var detail = context.noise(25, 7.0)
	var habitat: Dictionary = TerrainKernel.new().call("overview_shores",Vector2i.ONE * context.size,context.land,context.ocean_water())
	for y in range(2, context.size, STRIDE):
		for x in range(2, context.size, STRIDE):
			if not context.is_land(x, y): continue
			var coords = Vector2i(x / WorldTypes.CHUNK_SIZE, y / WorldTypes.CHUNK_SIZE)
			if not result.has(coords):
				var empty = PackedColorArray()
				empty.resize(OBJECTS * CHANNELS)
				empty.fill(Color(0, 0, 0, 0))
				result[coords] = empty
			var value = moisture.get_noise_2d(x, y) + detail.get_noise_2d(x, y) * 0.08
			var wet = context.profile.mud_density > 0.0 and value > 0.44 - (context.profile.mud_density - 1.0) * 0.12 and not context.reserved(Vector2i(x, y), 4)
			var suitability = 0.30 if wet else lerpf(0.65, 1.12, smoothstep(-0.25, 0.30, value))
			var probability = context.profile.tree_density * woodland.density(Vector2(x, y), suitability) * suitability
			if context.reserved(Vector2i(x, y)): probability = 0.0
			for offset in [Vector2i(-4, 0), Vector2i(4, 0), Vector2i(0, -4), Vector2i(0, 4)]:
				if not context.is_land(x + offset.x, y + offset.y): probability = 0.0
			# Expected crown area after root competition. Area averaging replaces
			# individual colour dots; this is a distant visual proxy, not game state.
			var spacing = woodland.root_spacing
			var coverage = probability / (1.0 + probability * PI * spacing * spacing * 0.5) * 21.4 * TREE_SCALE * TREE_SCALE
			if woodland.closed_canopy > 0.0:
				var stems = minf(probability, 1.0) / (1.0 + probability * 1.57 * maxf(0.0, spacing * spacing - 1.0))
				coverage = lerpf(coverage, 1.0 - exp(-stems * 2.15), woodland.closed_canopy)
			var samples: PackedColorArray = result[coords]
			var index = (posmod(y, WorldTypes.CHUNK_SIZE) / STRIDE) * GRID + posmod(x, WorldTypes.CHUNK_SIZE) / STRIDE
			samples[index] = Color(clampf(coverage, 0.0, 1.0), 1.0 if wet else 0.0, 0.0, 1.0)
			var cell = y * context.size + x
			var ground_sample = IslandGround.coarse(Vector2i(x,y), seed_value, heights[cell], habitat.coast_distance[cell], habitat.pool_distance[cell], coverage, wet)
			samples[index + GROUND] = IslandGround.PALETTE[IslandGround.kind(ground_sample)]
			var dx = (heights[cell + 1] - heights[cell - 1]) * -.068
			var dy = (heights[cell + context.size] - heights[cell - context.size]) * -.068
			var normal = Vector3(clampf(dx, -.32, .32), 1.0, clampf(dy, -.32, .32)).normalized()
			samples[index + GROUND_NORMAL] = Color(normal.x * .5 + .5, normal.y * .5 + .5, normal.z * .5 + .5,
				RESPONSE[IslandGround.kind(ground_sample)] / 1.12)
			result[coords] = samples
	return result
