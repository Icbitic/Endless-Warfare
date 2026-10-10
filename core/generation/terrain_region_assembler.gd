class_name TerrainRegionAssembler
extends RefCounted

# Copy terrain and decoration into region-owned chunks. Elevation has already
# been composed by WorldEnvironmentSampler; this stage does not shape coasts.
static func copy_island(chunks: Dictionary, feature: Dictionary, recipe: Dictionary, bounds: Rect2i, features: PackedInt32Array) -> void:
	var source: WorldData = feature.world
	var overlap: Rect2i = recipe.bounds.intersection(bounds)
	var chunk_area = WorldTypes.chunk_footprint(overlap)
	for cy in range(chunk_area.position.y, chunk_area.end.y):
		for cx in range(chunk_area.position.x, chunk_area.end.x):
			var coords = Vector2i(cx, cy)
			var area = Rect2i(coords * 32, Vector2i.ONE * 32).intersection(overlap)
			var chunk: WorldChunkData = chunks[coords]
			for y in range(area.position.y, area.end.y):
				for x in range(area.position.x, area.end.x):
					var local: Vector2i = Vector2i(x, y) - recipe.bounds.position
					var in_chunk = Vector2i(x, y) - coords * 32
					var index = in_chunk.y * 32 + in_chunk.x
					var owner = features[(y - bounds.position.y) * bounds.size.x + x - bounds.position.x]
					# The native compositor resolves finished land and whole basins
					# before storage slicing. No second topology/ownership rule here.
					if owner == recipe.code:
						var source_coords = WorldData.chunk_at(local)
						var source_chunk: WorldChunkData = source.chunks.get(source_coords)
						if source_chunk:
							var source_local = local - source_coords * WorldTypes.CHUNK_SIZE
							var source_index = source_local.y * WorldTypes.CHUNK_SIZE + source_local.x
							chunk.terrain[index] = source_chunk.terrain[source_index]
							chunk.water_bodies[index] = source_chunk.water_bodies[source_index]
						else:
							chunk.terrain[index] = WorldTypes.Tile.WATER
							chunk.water_bodies[index] = WorldTypes.WaterBody.OCEAN
	for source_coords in source.chunks:
		for local in source.chunks[source_coords].objects:
			var point: Vector2i = recipe.bounds.position + source_coords * 32 + Vector2i(local.x, local.y)
			if bounds.has_point(point):
				write_cell(chunks, point, local.z, source.chunks[source_coords].objects[local])

# Slice rows instead of copying individual elevation cells in GDScript.
static func from_heights(bounds: Rect2i, heights: PackedFloat32Array) -> Dictionary:
	assert(bounds.has_area() and bounds.position.x % WorldTypes.CHUNK_SIZE == 0 and bounds.position.y % WorldTypes.CHUNK_SIZE == 0 and bounds.size.x % WorldTypes.CHUNK_SIZE == 0 and bounds.size.y % WorldTypes.CHUNK_SIZE == 0, "Storage assembly requires complete chunk-aligned regions")
	assert(heights.size() == bounds.size.x * bounds.size.y, "Every region cell needs an elevation sample")
	var chunks = {}
	var footprint = WorldTypes.chunk_footprint(bounds)
	for cy in range(footprint.position.y, footprint.end.y):
		for cx in range(footprint.position.x, footprint.end.x):
			var coords = Vector2i(cx, cy)
			var chunk = WorldChunkData.new()
			var local = coords * WorldTypes.CHUNK_SIZE - bounds.position
			for y in range(WorldTypes.CHUNK_SIZE):
				var start = (local.y + y) * bounds.size.x + local.x
				chunk.elevation.append_array(heights.slice(start, start + WorldTypes.CHUNK_SIZE))
			chunks[coords] = chunk
	return chunks

static func write_cell(chunks: Dictionary, position: Vector2i, layer: int, tile: int) -> void:
	var coords = WorldData.chunk_at(position)
	if not chunks.has(coords):
		chunks[coords] = WorldChunkData.new()
	chunks[coords].set_cell(position - coords * WorldTypes.CHUNK_SIZE, layer, tile)
