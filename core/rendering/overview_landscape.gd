class_name OverviewLandscape
extends RefCounted

# Render the authoritative material and planting fields.
# One field sample covers 4x4 cells; chunk grids retain cross-border crowns.
const STRIDE = 4
const GRID = WorldTypes.CHUNK_SIZE / STRIDE
const OBJECTS = GRID * GRID
const GROUND = OBJECTS * 2
const GROUND_NORMAL = OBJECTS * 3
const CHANNELS = 4
const TREE_SCALE = LightloomTreeGeometry.DISPLAY_SCALE
# Include the base level's index and palette data in the cache budget.
static func _field_cost(levels: Array) -> int:
	var count := 0
	for level in levels:
		for field in level.values(): count += field.size()
	return count


# Loaded summaries retain their exact pigments. Keys include the identities and
# revisions of all nine dependency chunks, so edits and streamed replacements
# invalidate affected habitat fields without rebuilding unchanged neighbours.
static var _loaded_cache = GenerationCache.new(131072, func(value): return value.size())
static var _known_cache = GenerationCache.new(262144, _field_cost)

static func chunk_key(chunks: Dictionary, coords: Vector2i, seed_value: int) -> String:
	var identities = []
	for d in ChunkInterest.HALO:
		var chunk: Dictionary = chunks.get(coords + d,{})
		if not chunk.is_empty() and not chunk.has("source_id"): return ""
		identities.append([chunk.get("source_id",0),chunk.get("source_revision",0)])
	return JSON.stringify([seed_value,coords.x,coords.y,identities])

static func known_fields(chunks: Dictionary, seed_value: int, identity: String = "", climate: Dictionary = {}) -> Array:
	if identity.is_empty(): return mip_chain(from_chunks(chunks,seed_value,climate))
	var key = identity+":"+str(seed_value)+":"+JSON.stringify(climate)
	return _known_cache.get_or_build(key,func():
		var result = mip_chain(from_chunks(chunks,seed_value,climate))
		GenerationCache.freeze(result)
		return result)

static func from_chunks(chunks: Dictionary, seed_value: int = 0, climate: Dictionary = {}) -> Dictionary:
	var result: Dictionary = {}
	var roots: Array[Vector2i] = []
	# An unbounded temporary world otherwise defaults to an equatorial climate.
	# Carry the native snapshot's actual geography and its independent climate
	# seed; manual worlds explicitly disable regional habitat classification.
	var world = WorldData.new(climate.get("size",0), seed_value)
	world.climate_enabled = climate.get("enabled",false)
	world.climate_offset = climate.get("offset",Vector2i.ZERO)
	world.climate_seed = climate.get("seed",seed_value)
	var habitat_key = JSON.stringify([world.map_size,world.climate_enabled,world.climate_offset,world.climate_seed])
	for coords in chunks:
		var chunk = WorldChunkData.new()
		chunk.terrain = chunks[coords].terrain
		chunk.objects.assign(chunks[coords].objects)
		chunk.settlement = chunks[coords].get("settlement", chunk.settlement)
		chunk.water_bodies = chunks[coords].get("water_bodies", chunk.water_bodies)
		chunk.elevation = chunks[coords].get("elevation", PackedFloat32Array())
		chunk.landform_height = chunks[coords].get("landform_height", PackedFloat32Array())
		world.chunks[coords] = chunk
	for coords in chunks:
		var chunk: Dictionary = chunks[coords]
		var key = chunk_key(chunks,coords,seed_value)
		result[coords] = _base_chunk(world,coords,chunk) if key.is_empty() else _loaded_cache.get_or_build(key+":"+habitat_key,func(): return _base_chunk(world,coords,chunk))
		for local in chunk.objects:
			if chunk.objects[local] == WorldTypes.Tile.TREE: roots.append(coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x,local.y))

	return RenderKernel.overview_canopy(result, roots, TREE_SCALE)

static func _base_chunk(world: WorldData, coords: Vector2i, chunk: Dictionary) -> PackedColorArray:
	var ground = IslandGround.new(world, coords, 2, true) if chunk.terrain.has(WorldTypes.Tile.LAND) or chunk.terrain.has(WorldTypes.Tile.MUD) else null
	var samples := RenderKernel.overview_ground(chunk.terrain,
		ground._kinds if ground else PackedByteArray(),
		ground._habitat_relief if ground else PackedVector4Array(),
		ground.palette if ground else PackedColorArray(), FoliageChunkBuilder.GROUND_SCALE)
	for local in chunk.objects:
		if local.z == WorldTypes.Layer.ROOF:
			var visual = world.content.visual_for(chunk.objects[local])
			var area = 0.0
			for part in world.content.shadow_profiles()[visual.shadow].parts:
				area += float(part.size[0])*float(part.size[2])/64.0
			var roof_index = OBJECTS + (local.y / STRIDE) * GRID + local.x / STRIDE
			var roof_sample = samples[roof_index]
			roof_sample.a += minf(area,1.0)/(STRIDE*STRIDE)
			samples[roof_index] = roof_sample
		if chunk.objects[local] != WorldTypes.Tile.TREE and local.z in [WorldTypes.Layer.WALL,WorldTypes.Layer.FLOOR,WorldTypes.Layer.PATH]:
			var index = OBJECTS + (local.y / STRIDE) * GRID + local.x / STRIDE
			var c = samples[index]
			if local.z == WorldTypes.Layer.WALL: c.r += 1.0 / (STRIDE * STRIDE)
			elif local.z == WorldTypes.Layer.FLOOR: c.g += 1.0 / (STRIDE * STRIDE)
			else: c.b += 1.0 / (STRIDE * STRIDE)
			samples[index] = c
	return samples

static func mip_chain(base: Dictionary) -> Array:
	var result: Array = [base]
	for level in range(1, 6):
		var parent: Dictionary = {}
		for coords in result[-1]:
			var target = Vector2i(WorldTypes.floor_div(coords.x, 2), WorldTypes.floor_div(coords.y, 2))
			if not parent.has(target):
				var empty = PackedColorArray()
				empty.resize(OBJECTS * CHANNELS)
				empty.fill(Color(0, 0, 0, 0))
				parent[target] = empty
			var samples: PackedColorArray = parent[target]
			var source: PackedColorArray = result[-1][coords]
			var offset = Vector2i(posmod(coords.x, 2), posmod(coords.y, 2)) * (GRID / 2)
			for y in range(GRID):
				for x in range(GRID):
					var next = (offset.y + y / 2) * GRID + offset.x + x / 2
					for channel in range(CHANNELS):
						samples[next + OBJECTS * channel] += source[y * GRID + x + OBJECTS * channel] * 0.25
			parent[target] = samples
		result.append(parent)
	return result

static func sample_levels(levels: Array, point: Vector2i, sample_step: int, offset: int = 0) -> Color:
	var level = 0
	var scale = 1
	while level + 1 < levels.size() and STRIDE * scale < sample_step:
		level += 1
		scale *= 2
	return sample(levels[level], point, offset, scale)

static func sample(fields: Dictionary, point: Vector2i, offset: int = 0, scale: int = 1) -> Color:
	var period = STRIDE * scale
	var grid = Vector2i(WorldTypes.floor_div(point.x, period), WorldTypes.floor_div(point.y, period))
	var fraction = Vector2(posmod(point.x, period), posmod(point.y, period)) / period - Vector2.ONE * 0.5
	var first = grid + Vector2i(fraction.floor())
	var weight = fraction - fraction.floor()
	return _at(fields, first, offset).lerp(_at(fields, first + Vector2i.RIGHT, offset), weight.x).lerp(
		_at(fields, first + Vector2i.DOWN, offset).lerp(_at(fields, first + Vector2i.ONE, offset), weight.x), weight.y)

static func _at(fields: Dictionary, grid: Vector2i, offset: int) -> Color:
	var coords = Vector2i(WorldTypes.floor_div(grid.x, GRID), WorldTypes.floor_div(grid.y, GRID))
	if not fields.has(coords): return Color(0, 0, 0, 0)
	return fields[coords][offset + posmod(grid.y, GRID) * GRID + posmod(grid.x, GRID)]
