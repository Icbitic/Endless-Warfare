class_name IslandCoastDepth
extends RefCounted

const DIAGONAL = 1.4142135623730951
# Reconcile bathymetry with the FINAL coast, including cleanup and pools.
# A two-pass octile distance transform has linear cost and no scene state.
static func apply(heights: PackedFloat32Array, context: TerrainGenerationContext, radius: int) -> void:
	var distance = PackedFloat32Array()
	distance.resize(heights.size())
	for index in range(distance.size()):
		distance[index] = 0.0 if context.land[index] != 0 else 100000.0
	var size = context.size
	for y in range(size):
		for x in range(size):
			var index = y * size + x
			if x > 0:
				distance[index] = minf(distance[index], distance[index - 1] + 1.0)
			if y > 0:
				distance[index] = minf(distance[index], distance[index - size] + 1.0)
				if x > 0:
					distance[index] = minf(distance[index], distance[index - size - 1] + DIAGONAL)
				if x < size - 1:
					distance[index] = minf(distance[index], distance[index - size + 1] + DIAGONAL)
	for y in range(size - 1, -1, -1):
		for x in range(size - 1, -1, -1):
			var index = y * size + x
			if x < size - 1:
				distance[index] = minf(distance[index], distance[index + 1] + 1.0)
			if y < size - 1:
				distance[index] = minf(distance[index], distance[index + size] + 1.0)
				if x > 0:
					distance[index] = minf(distance[index], distance[index + size - 1] + DIAGONAL)
				if x < size - 1:
					distance[index] = minf(distance[index], distance[index + size + 1] + DIAGONAL)
	var ocean = context.ocean_water()
	for y in range(size):
		for x in range(size):
			var index = y * size + x
			if context.land[index] != 0:
				continue
			var d = distance[index]
			var depth = -heights[index]
			var shoal = minf(depth, 0.6 + d * 0.85 + d * d * 0.055)
			if ocean[index] == 0:
				heights[index] = -minf(shoal, 4.0 + d * 0.18)
			else:
				# Compact support meets the regional seabed exactly at every edge,
				# including tiny islets whose whole feature is only a few cells.
				var border = mini(mini(x, y), mini(size - 1 - x, size - 1 - y))
				var edge = 1.0 - smoothstep(0.0, minf(12.0, radius * 0.12), float(border))
				if d <= 1.01:
					edge = 0.0
				heights[index] = -lerpf(shoal, depth, edge)
