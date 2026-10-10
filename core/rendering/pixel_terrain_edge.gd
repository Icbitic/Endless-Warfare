class_name PixelTerrainEdge
extends RefCounted

# Tiny, clustered teeth on material joins, rather than noise in their interiors.
# Keep the outer pixel ring untouched: neighbouring corner tiles must agree
# even when their other two materials differ. This runs only at atlas compile.
const HORIZONTAL = [0, 0, 1, 1, 0, -1, 0, 0]
const VERTICAL = [0, 0, -1, 0, 1, 1, 0, 0]

static func offset(point: Vector2) -> Vector2:
	var pixel = Vector2i(point.floor())
	if pixel.x < 1 or pixel.x > 6 or pixel.y < 1 or pixel.y > 6:
		return Vector2.ZERO
	return Vector2(HORIZONTAL[pixel.y], VERTICAL[pixel.x])
