class_name IslandContour
extends RefCounted

# Joined headlands form the large silhouette. Warping and coastal erosion add
# detail at smaller scales rather than decorating a single elliptical island.
static func build(context: TerrainGenerationContext, rng: RandomNumberGenerator, rx: float, ry: float, salt: int) -> Dictionary:
	var angle = rng.randf_range(0.0, TAU)
	var cosine = cos(angle)
	var sine = sin(angle)
	var broad = context.noise(201 + salt * 3, maxf(12.0, maxf(rx, ry) * 0.75), 3)
	var warp = context.noise(202 + salt * 3, maxf(12.0, maxf(rx, ry) * 1.2), 2)
	var detail = context.noise(203 + salt * 3, maxf(5.0, minf(rx, ry) * 0.15))
	var lobes: Array[Vector3] = [Vector3(0.0, 0.0, rng.randf_range(0.48, 0.66))]
	var style = rng.randi_range(0, 3)
	if style == 0:
		for _lobe in range(rng.randi_range(3, 5)):
			var offset = Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(0.35, 0.68)
			lobes.append(Vector3(offset.x, offset.y, rng.randf_range(0.28, 0.48)))
	elif style == 1:
		for step in range(-2, 3):
			lobes.append(Vector3(step * 0.39, sin(step * 1.1) * rng.randf_range(0.18, 0.4), rng.randf_range(0.24, 0.43)))
	elif style == 2:
		for step in range(5):
			var theta = step * 0.55
			lobes.append(Vector3(sin(theta) * 0.84, (1.0 - cos(theta)) * 0.68, rng.randf_range(0.25, 0.38)))
	else:
		var heading = rng.randf_range(0.0, TAU)
		for step in range(1, 4):
			var offset = Vector2.from_angle(heading + step * 0.32) * (step * 0.29)
			lobes.append(Vector3(offset.x, offset.y, rng.randf_range(0.28, 0.48)))
		lobes.append(Vector3(-0.48, 0.18, 0.4))
	var bays: Array[Vector3] = []
	for _bay in range(rng.randi_range(1, 3)):
		var offset = Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(0.8, 1.2)
		bays.append(Vector3(offset.x, offset.y, rng.randf_range(0.25, 0.55)))
	var radius = ceili(maxf(rx, ry) * 2.0)
	var width = radius * 2 + 1
	var mask = PackedByteArray()
	mask.resize(width * width)
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var point = Vector2((x * cosine + y * sine) / rx, (-x * sine + y * cosine) / ry)
			point += Vector2(warp.get_noise_2d(x, y), warp.get_noise_2d(x + 791, y - 463)) * 0.24
			var field = -10.0
			for lobe in lobes:
				var value = lobe.z - point.distance_to(Vector2(lobe.x, lobe.y))
				var h = maxf(0.2 - absf(field - value), 0.0) / 0.2
				field = maxf(field, value) + h * h * 0.05
			field += broad.get_noise_2d(x, y) * context.profile.coast_roughness * 0.26 + detail.get_noise_2d(x, y) * 0.035
			for bay in bays:
				field = minf(field, point.distance_to(Vector2(bay.x, bay.y)) - bay.z)
			field = maxf(field, 0.3 - point.length())
			mask[(y + radius) * width + x + radius] = int(field > 0.0)
	# Retain the connected interior and discard isolated pixel fragments.
	var first = radius * width + radius
	var queue = PackedInt32Array([first])
	mask[first] = 2
	var head = 0
	var points = PackedVector2Array()
	var bounds = Rect2i(Vector2i.ZERO, Vector2i.ONE)
	while head < queue.size():
		var cell = queue[head]
		head += 1
		var local = Vector2i(cell % width, cell / width)
		var point = local - Vector2i.ONE * radius
		points.append(Vector2(point))
		bounds = bounds.expand(point)
		for direction in TerrainGenerationContext.NEIGHBORS:
			var next = local + direction
			if next.x >= 0 and next.y >= 0 and next.x < width and next.y < width:
				var index = next.y * width + next.x
				if mask[index] == 1:
					mask[index] = 2
					queue.append(index)
	return {"points": points, "bounds": bounds}
