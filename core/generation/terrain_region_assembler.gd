class_name TerrainRegionAssembler
extends RefCounted

# Copy a complete feature into region-owned chunks. Offsets and clipping stay
# integer-addressed, including negative coordinates; no source buffer is shared.
static func copy_feature(chunks: Dictionary, source: WorldData, origin: Vector2i, bounds: Rect2i, heights: PackedFloat32Array = PackedFloat32Array()) -> void:
	var overlap = Rect2i(origin, Vector2i.ONE * source.map_size).intersection(bounds)
	for y in range(overlap.position.y, overlap.end.y):
		for x in range(overlap.position.x, overlap.end.x):
			var point = Vector2i(x, y)
			var local = point - origin
			var tile = source.get_cell(local.x, local.y, 0)
			if not heights.is_empty():
				var coords = WorldData.chunk_at(point)
				if not chunks.has(coords):
					chunks[coords] = WorldChunkData.new()
					chunks[coords].elevation.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)
				var in_chunk = point - coords * WorldTypes.CHUNK_SIZE
				chunks[coords].elevation[in_chunk.y * WorldTypes.CHUNK_SIZE + in_chunk.x] = heights[local.y * source.map_size + local.x]
				chunks[coords].terrain[in_chunk.y * WorldTypes.CHUNK_SIZE + in_chunk.x] = tile
			elif tile != WorldTypes.Tile.WATER:
				write_cell(chunks, point, 0, tile)
	for source_coords in source.chunks:
		for local in source.chunks[source_coords].objects:
			var point = origin + source_coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if bounds.has_point(point):
				write_cell(chunks, point, local.z, source.chunks[source_coords].objects[local])

static func write_cell(chunks: Dictionary, position: Vector2i, layer: int, tile: int) -> void:
	var coords = WorldData.chunk_at(position)
	if not chunks.has(coords):
		chunks[coords] = WorldChunkData.new()
	chunks[coords].set_cell(position - coords * WorldTypes.CHUNK_SIZE, layer, tile)
