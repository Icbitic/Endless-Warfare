class_name LandscapePass
extends RefCounted

func complete(context: TerrainGenerationContext, heights: PackedFloat32Array) -> void:
	_smooth(context)
	context.protect_start()
	_basins(context, heights)
	context.protect_start()
	context.find_islands()

func _smooth(context: TerrainGenerationContext) -> void:
	context.land = TerrainKernel.new().smooth_land(Vector2i.ONE * context.size, context.land)

# Follow the lower contours, biased by the long axis of the local valley.
# The short-axis width limits the influence of distant depressions.
func _basins(context: TerrainGenerationContext, heights: PackedFloat32Array) -> void:
	if context.size < 64 or context.profile.pond_density == 0.0:
		return
	var rng = context.random(22)
	var noise = context.noise(23, 11.0)
	var reach = rng.randf_range(1.08, 1.86)
	var count = clampi(roundi(context.land_cells / 8000.0 * context.profile.pond_density * rng.randf_range(0.48, 1.79)), 0, 4)
	var size = context.size
	for _pool in range(count):
		var radius = rng.randf_range(3.25, 6.1) * clampf(size / 256.0, 0.75, 1.6)
		var stretch = clampf(reach + rng.randf_range(-0.55, 0.55), 1.0, 2.18)
		var width = maxf(1.75, radius / stretch - .65)
		var length = radius * stretch - .6
		var bend = rng.randf_range(-1.0, 1.0) * sqrt(stretch - 1.0) * 1.5
		# Prefer lows with higher lips and little cross-slope. Sampling the
		# same number of candidates keeps the next lake's random stream fixed.
		var best = INF
		var center = Vector2i.ZERO
		var r = ceili(width + 4)
		var tangent = Vector2.RIGHT
		for _attempt in range(40):
			var p = Vector2i(rng.randi_range(r, size - 1 - r), rng.randi_range(r, size - 1 - r))
			var i = p.y * size + p.x
			if context.land[i] == 0 or context.reserved(p, r): continue
			var dx = heights[i + r] - heights[i - r]
			var dy = heights[i + r * size] - heights[i - r * size]
			var lip = (heights[i - r] + heights[i + r] + heights[i - r * size] + heights[i + r * size]) * .25
			var score = heights[i] * 2.35 - lip * 2.0 + (absf(dx) + absf(dy)) * .37
			if score < best and _dry_disk(context, p, r):
				best = score
				center = p
				tangent = Vector2(-dy, dx).normalized() if dx != 0 or dy != 0 else Vector2.RIGHT
		if center == Vector2i.ZERO: continue
		var hollow = _fill_basin(context, heights, noise, center, tangent, length, width, bend)
		if hollow.size() < 10: continue
		# Water occupies whole two-cell squares, with at least a two-cell
		# join between adjacent samples, even around a tight bend.
		for point in hollow:
			var i = int(point.y) * size + int(point.x)
			for j: int in [i, i + 1, i + size, i + size + 1]:
				context.land[j] = 0
				heights[j] = minf(heights[j], -point.z)
		context.pond_count += 1

# Flood only the part connected to the source. Record depth with each
# coordinate and commit the footprint only after all its banks pass.
func _fill_basin(context: TerrainGenerationContext, heights: PackedFloat32Array, noise: FastNoiseLite,
		center: Vector2i, axis: Vector2, length: float, width: float, bend: float) -> PackedVector3Array:
	var size = context.size
	var across = axis.orthogonal()
	var start = center.y * size + center.x
	var visited: Dictionary[int, bool] = {start: true}
	var depth = minf(18.0, width * 3.5)
	var queue = PackedVector3Array([Vector3(center.x, center.y, depth)])
	var cursor = 0
	while cursor < queue.size():
		var current = queue[cursor]
		var head = int(current.y) * size + int(current.x)
		cursor += 1
		for i: int in [head - 1, head + 1, head - size, head + size]:
			if visited.has(i): continue
			visited[i] = true
			var p = Vector2i(i % size, i / size)
			var delta = Vector2(p - center)
			var dx = delta.dot(axis) / length
			var dy = delta.dot(across) / width - bend * dx * dx
			var relief = clampf((heights[i] - heights[start]) / (width * 1.7), -1.0, 1.0)
			var basin = 1.0 - dx * dx - dy * dy - relief * .7 - noise.get_noise_2d(p.x, p.y) * .9
			if basin <= 0.0: continue
			if context.reserved(p, 5) or not _clear_bank(context, p, i - head):
				return PackedVector3Array()
			queue.append(Vector3(p.x, p.y, depth * minf(1.0, basin)))
	return queue

# A 2×2 patch with a two-cell dry bank. The parent already tested
# everything except the leading strip. The initial dry disk covers the root.
func _clear_bank(context: TerrainGenerationContext, p: Vector2i, step: int) -> bool:
	var size = context.size
	if p.x < 2 or p.y < 2 or p.x + 3 >= size or p.y + 3 >= size:
		return false
	var along = size if absi(step) == 1 else 1
	var first = (p.y - 2) * size + p.x - 2 + maxi(0, step) * 5
	for n in 6:
		if context.land[first + along * n] == 0: return false
	return true

func _dry_disk(context: TerrainGenerationContext, pos: Vector2i, radius: int) -> bool:
	# Each caller places the center at least a radius from the grid edge.
	# Scan just the horizontal spans instead of testing every point twice.
	var land = context.land
	for dy in range(-radius, radius + 1):
		var row = (pos.y + dy) * context.size + pos.x
		var reach = int(sqrt(radius * radius - dy * dy))
		for i in range(row - reach, row + reach + 1):
			if land[i] == 0: return false
	return true
