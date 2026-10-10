class_name WaterSurfaceBuilder
extends RefCounted

# Worker-owned presentation data. The 16-cell halo covers the entire bounded
# shoreline transform; a shared one-cell texture border makes interpolation at
# chunk seams independent of build order, floating origin and residency.
const HALO = 16
const REACH = 14.0
const INPUT_SIZE = WorldTypes.CHUNK_SIZE + HALO * 2
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 2
const MAX_DEPTH = 128.0

static func build(world: WorldData, coords: Vector2i, kernel: TerrainKernel) -> PackedByteArray:
	var origin = coords * WorldTypes.CHUNK_SIZE - Vector2i.ONE * HALO
	var area = Rect2i(origin, Vector2i.ONE * INPUT_SIZE)
	var land = PackedByteArray()
	land.resize(INPUT_SIZE * INPUT_SIZE)
	for chunk_coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[chunk_coords]
		var base: Vector2i = chunk_coords * WorldTypes.CHUNK_SIZE
		var overlap = Rect2i(base, Vector2i.ONE * WorldTypes.CHUNK_SIZE).intersection(area)
		for y in range(overlap.position.y, overlap.end.y):
			for x in range(overlap.position.x, overlap.end.x):
				land[(y - origin.y) * INPUT_SIZE + x - origin.x] = int(chunk.terrain[(y - base.y) * 32 + x - base.x] != WorldTypes.Tile.WATER)
	var distances = kernel.distance_grid(Vector2i.ONE * INPUT_SIZE, land, int(REACH))
	var water_sources = PackedByteArray()
	water_sources.resize(land.size())
	for index in range(land.size()):
		water_sources[index] = 1 - land[index]
	var banks = kernel.distance_grid(Vector2i.ONE * INPUT_SIZE, water_sources, int(REACH))
	var data = PackedByteArray()
	data.resize(FIELD_SIZE * FIELD_SIZE * 4)
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var point = coords * WorldTypes.CHUNK_SIZE + Vector2i(x - 1, y - 1)
			var chunk_coords = WorldData.chunk_at(point)
			var local = point - chunk_coords * WorldTypes.CHUNK_SIZE
			var index = local.y * WorldTypes.CHUNK_SIZE + local.x
			var distance = minf(distances[(y + HALO - 1) * INPUT_SIZE + x + HALO - 1], REACH)
			var depth = 0.7 + distance * 0.85
			var body = WorldTypes.WaterBody.OCEAN
			var water = true
			if world.chunks.has(chunk_coords):
				var chunk: WorldChunkData = world.chunks[chunk_coords]
				body = chunk.water_bodies[index]
				water = chunk.terrain[index] == WorldTypes.Tile.WATER
				if not chunk.elevation.is_empty():
					depth = maxf(0.0, -chunk.elevation[index])
			if body == WorldTypes.WaterBody.POND:
				depth = minf(depth, 4.0)
			var output = (y * FIELD_SIZE + x) * 4
			var signed_distance = distance if water else -minf(banks[(y + HALO - 1) * INPUT_SIZE + x + HALO - 1], REACH)
			# Square-root depth packing retains useful precision in the shallows.
			data[output] = roundi(sqrt(clampf(depth / MAX_DEPTH, 0.0, 1.0)) * 255.0)
			data[output + 1] = roundi((0.5 + signed_distance / (REACH * 2.0)) * 255.0)
			data[output + 2] = 255 if body == WorldTypes.WaterBody.POND else 0
			data[output + 3] = 255 if water else 0
	return data
