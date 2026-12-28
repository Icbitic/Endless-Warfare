class_name TrailCurve
extends RefCounted

# Pure geometry: continuous curves become a cardinal, one-cell centerline.
# Terrain checks and tile placement belong to the caller, keeping the same
# rasterizer usable for yard layouts and roads between sites.
static func cubic(start: Vector2, first: Vector2, second: Vector2, end: Vector2) -> Array[Vector2i]:
	return TerrainKernel.trail_curve(start, first, second, end)

static func line(start: Vector2i, end: Vector2i) -> Array[Vector2i]:
	var delta = Vector2(end - start)
	return cubic(Vector2(start), Vector2(start) + delta / 3.0, Vector2(start) + delta * 2.0 / 3.0, Vector2(end))
