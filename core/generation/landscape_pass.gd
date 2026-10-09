class_name LandscapePass
extends RefCounted

func complete(context: TerrainGenerationContext) -> void:
	_smooth(context)
	context.protect_start()
	_pools(context)
	context.protect_start()
	_ocean_margin(context)
	context.find_islands()

func _ocean_margin(context: TerrainGenerationContext) -> void:
	# Keep this invariant after smoothing, pools and the protected clearing.
	var size = context.size
	var margin = context.profile.ocean_margin(size)
	for y in range(size):
		var edge_row = y < margin or y >= size - margin
		for x in range(size if edge_row else margin):
			context.land[y * size + x] = 0
			if not edge_row:
				context.land[y * size + size - 1 - x] = 0

func _smooth(context: TerrainGenerationContext) -> void:
	# Reading a separate buffer avoids scan-order-dependent coast repairs.
	var source = context.land.duplicate()
	var size = context.size
	for y in range(1, size - 1):
		for x in range(1, size - 1):
			var cell = y * size + x
			var neighbors = int(source[cell - size - 1]) + int(source[cell - size]) + int(source[cell - size + 1])
			neighbors += int(source[cell - 1]) + int(source[cell + 1])
			neighbors += int(source[cell + size - 1]) + int(source[cell + size]) + int(source[cell + size + 1])
			if neighbors <= 2:
				context.land[cell] = 0
			elif neighbors >= 6:
				context.land[cell] = 1

func _pools(context: TerrainGenerationContext) -> void:
	if context.size < 64 or context.profile.pond_density == 0.0:
		return
	var rng = context.random(22)
	var outline = context.noise(23, 11.0)
	var count = clampi(roundi(context.land_cells / 8000.0 * context.profile.pond_density * rng.randf_range(0.8, 1.8)), 1, 4)
	for _pool in range(count):
		for _attempt in range(24):
			var radius = rng.randf_range(2.5, 6.0) * clampf(context.size / 256.0, 0.6, 1.6)
			var margin = ceili(radius * 1.6) + 2
			if context.size < margin * 2 + 1:
				continue
			var pos = Vector2i(rng.randi_range(margin, context.size - margin - 1), rng.randi_range(margin, context.size - margin - 1))
			if context.reserved(pos, margin + 3) or not _dry_disk(context, pos, margin):
				continue
			_pond(context, pos, radius, outline, rng)
			context.pond_count += 1
			break

func _pond(context: TerrainGenerationContext, pos: Vector2i, radius: float, outline: FastNoiseLite, rng: RandomNumberGenerator) -> void:
	var angle = rng.randf_range(0.0, TAU)
	var ratio = rng.randf_range(0.75, 1.35)
	var cosine = cos(angle)
	var sine = sin(angle)
	var bounds = ceili(radius * 1.6)
	for y in range(pos.y - bounds, pos.y + bounds + 1):
		for x in range(pos.x - bounds, pos.x + bounds + 1):
			var dx = x - pos.x
			var dy = y - pos.y
			var nx = (dx * cosine + dy * sine) / (radius * ratio)
			var ny = (-dx * sine + dy * cosine) / (radius / ratio)
			if nx * nx + ny * ny < 1.0 + outline.get_noise_2d(x, y) * 0.4:
				context.land[y * context.size + x] = 0

func _dry_disk(context: TerrainGenerationContext, pos: Vector2i, radius: int) -> bool:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if dx * dx + dy * dy <= radius * radius and not context.is_land(pos.x + dx, pos.y + dy):
				return false
	return true
