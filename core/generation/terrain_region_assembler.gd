class_name TerrainRegionAssembler
extends RefCounted

# Copy terrain and decoration into region-owned chunks. Elevation has already
# been composed by WorldEnvironmentSampler; this stage does not shape coasts.
static func copy_island(chunks: Dictionary, feature: Dictionary, recipe: Dictionary, bounds: Rect2i, features: PackedInt32Array) -> void:
	var source: Dictionary = feature.chunks
	var overlap: Rect2i = recipe.bounds.intersection(bounds)
	# Intersect the two chunk grids once per block. An island chunk can
	# straddle up to four storage chunks when its origin is off the grid.
	var side = WorldTypes.CHUNK_SIZE
	var source_area = WorldTypes.chunk_footprint(Rect2i(overlap.position - recipe.bounds.position, overlap.size))
	var code: int = recipe.code
	for sy in range(source_area.position.y, source_area.end.y):
		for sx in range(source_area.position.x, source_area.end.x):
			var source_coords = Vector2i(sx, sy)
			if not source.has(source_coords): continue
			var data: Variant = source[source_coords]
			var terrain: PackedInt32Array = data.terrain
			var bodies: PackedByteArray = data.water_bodies
			var origin: Vector2i = recipe.bounds.position + source_coords * side
			for local in data.objects:
				var point = origin + Vector2i(local.x, local.y)
				if bounds.has_point(point):
					write_cell(chunks, point, local.z, data.objects[local])
			var settlement: PackedByteArray = data.settlement
			var block = Rect2i(origin, Vector2i.ONE * side).intersection(overlap)
			var targets = WorldTypes.chunk_footprint(block)
			for cy in range(targets.position.y, targets.end.y):
				for cx in range(targets.position.x, targets.end.x):
					var coords = Vector2i(cx, cy)
					var chunk: WorldChunkData = chunks[coords]
					var area = Rect2i(coords * side, Vector2i.ONE * side).intersection(block)
					var first = area.position
					for y in range(first.y, area.end.y):
						var owner = (y - bounds.position.y) * bounds.size.x + first.x - bounds.position.x
						var src = (y - origin.y) * side + first.x - origin.x
						var dst = (y - cy * side) * side + first.x - cx * side
						for i in range(area.size.x):
							if features[owner + i] == code:
								chunk.terrain[dst + i] = terrain[src + i]
								chunk.water_bodies[dst + i] = bodies[src + i]
						if not settlement.is_empty():
							for i in range(area.size.x):
								var finish = settlement[src + i]
								var fixture = settlement[src + i + WorldChunkData.Settlement.CELLS]
								if (finish or fixture) and features[owner + i] == code:
									chunk.decorate(dst + i, finish, fixture)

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
