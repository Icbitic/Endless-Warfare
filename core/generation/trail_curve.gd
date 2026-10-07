class_name TrailCurve
extends RefCounted

# Pure geometry: continuous curves become a cardinal, one-cell centerline.
# Terrain checks and tile placement belong to the caller, keeping the same
# rasterizer usable for yard layouts and roads between sites.
static func cubic(start: Vector2, first: Vector2, second: Vector2, end: Vector2) -> Array[Vector2i]:
	var samples = PackedVector2Array()
	var steps = maxi(1, ceili((start.distance_to(first) + first.distance_to(second) + second.distance_to(end)) * 4.0))
	for index in range(steps + 1):
		var t = float(index) / steps
		var u = 1.0 - t
		samples.append(start * u * u * u + first * 3.0 * u * u * t + second * 3.0 * u * t * t + end * t * t * t)
	return _rasterize(samples)

static func line(start: Vector2i, end: Vector2i) -> Array[Vector2i]:
	var delta = Vector2(end - start)
	return cubic(Vector2(start), Vector2(start) + delta / 3.0, Vector2(start) + delta * 2.0 / 3.0, Vector2(end))

static func _rasterize(samples: PackedVector2Array) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if samples.is_empty():
		return cells
	var current = Vector2i(samples[0].round())
	cells.append(current)
	for sample in samples:
		var target = Vector2i(sample.round())
		while current != target:
			var horizontal = current + Vector2i(signi(target.x - current.x), 0)
			var vertical = current + Vector2i(0, signi(target.y - current.y))
			if current.x == target.x:
				current = vertical
			elif current.y == target.y:
				current = horizontal
			else:
				current = horizontal if Vector2(horizontal).distance_squared_to(sample) <= Vector2(vertical).distance_squared_to(sample) else vertical
			cells.append(current)
	return cells
