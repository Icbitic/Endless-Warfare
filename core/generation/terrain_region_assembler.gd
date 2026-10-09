class_name TerrainRegionAssembler
extends RefCounted

# Copy a complete feature into region-owned chunks. Offsets and clipping stay
# integer-addressed, including negative coordinates; no source buffer is shared.
static func copy_feature(chunks: Dictionary, source: WorldData, origin: Vector2i, bounds: Rect2i) -> void:
	var overlap = Rect2i(origin, Vector2i.ONE * source.map_size).intersection(bounds)
	for y in range(overlap.position.y, overlap.end.y):
		for x in range(overlap.position.x, overlap.end.x):
			var point = Vector2i(x, y)
			var local = point - origin
			var tile = source.get_cell(local.x, local.y, 0)
			if tile != WorldTypes.Tile.WATER:
				write_cell(chunks, point, 0, tile)
	for source_coords in source.chunks:
		for local in source.chunks[source_coords].objects:
			var point = origin + source_coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if bounds.has_point(point):
				write_cell(chunks, point, local.z, source.chunks[source_coords].objects[local])

static func copy_island(chunks: Dictionary, feature: Dictionary, recipe: Dictionary, bounds: Rect2i, arch: Dictionary) -> void:
	var source: WorldData = feature.world
	var overlap: Rect2i = recipe.bounds.intersection(bounds)
	var chunk_area = OceanAtlas._chunk_footprint(overlap)
	for cy in range(chunk_area.position.y, chunk_area.end.y):
		for cx in range(chunk_area.position.x, chunk_area.end.x):
			var coords = Vector2i(cx, cy)
			var owner = OceanAtlas.reservation_at(arch, coords)
			if owner != 0 and owner != recipe.code:
				continue
			var area = Rect2i(coords * 32, Vector2i.ONE * 32).intersection(overlap)
			var chunk: WorldChunkData = chunks[coords]
			for y in range(area.position.y, area.end.y):
				for x in range(area.position.x, area.end.x):
					var local: Vector2i = Vector2i(x, y) - recipe.bounds.position
					var in_chunk = Vector2i(x, y) - coords * 32
					var index = in_chunk.y * 32 + in_chunk.x
					var height: float = feature.heights[local.y * source.map_size + local.x]
					if owner == recipe.code:
						chunk.elevation[index] = height
						chunk.terrain[index] = source.get_cell(local.x, local.y, 0)
					else:
						# Water aprons combine by the shallowest slope. Reserved
						# chunks use their own finished island exactly.
						chunk.elevation[index] = maxf(chunk.elevation[index], height)
	for source_coords in source.chunks:
		for local in source.chunks[source_coords].objects:
			var point: Vector2i = recipe.bounds.position + source_coords * 32 + Vector2i(local.x, local.y)
			if bounds.has_point(point) and OceanAtlas.reservation_at(arch, WorldData.chunk_at(point)) == recipe.code:
				write_cell(chunks, point, local.z, source.chunks[source_coords].objects[local])

static func write_cell(chunks: Dictionary, position: Vector2i, layer: int, tile: int) -> void:
	var coords = WorldData.chunk_at(position)
	if not chunks.has(coords):
		chunks[coords] = WorldChunkData.new()
	chunks[coords].set_cell(position - coords * WorldTypes.CHUNK_SIZE, layer, tile)
