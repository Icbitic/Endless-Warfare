class_name LandscapePass
extends RefCounted

func generate(context: TerrainGenerationContext) -> void:
	_coast(context)
	complete(context)

func complete(context: TerrainGenerationContext) -> void:
	_smooth(context)
	context.protect_start()
	_waterways(context)
	context.protect_start()
	_ocean_margin(context)
	context.find_islands()

func _coast(context: TerrainGenerationContext) -> void:
	if context.size >= OceanLayoutPass.MIN_SIZE and context.profile.ocean_density > 0.0:
		OceanLayoutPass.new().generate(context)
		return
	if context.size >= 128 and context.profile.island_density > 0.0:
		ArchipelagoPass.new().generate(context)
		return
	var size = context.size
	var rng = context.random(11)
	var broad = context.noise(12, size / 2.8, 3)
	var detail = context.noise(13, 28.0)
	var angle = rng.randf_range(0.0, TAU)
	var cosine = cos(angle)
	var sine = sin(angle)
	var margin = context.profile.ocean_margin(size)
	var span = size - margin * 2
	var rx = span * rng.randf_range(0.43, 0.48)
	var ry = span * rng.randf_range(0.39, 0.47)
	var offset = Vector2(span * rng.randf_range(-0.025, 0.025), span * rng.randf_range(-0.025, 0.025))
	var fit = _fit_coast(context, cosine, sine, rx, ry, offset, broad, detail)
	rx *= fit
	ry *= fit
	for y in range(1, size - 1):
		for x in range(1, size - 1):
			var dx = x - context.center.x - offset.x
			var dy = y - context.center.y - offset.y
			var nx = (dx * cosine + dy * sine) / rx
			var ny = (-dx * sine + dy * cosine) / ry
			var contour = 1.0 - nx * nx - ny * ny
			contour += broad.get_noise_2d(x, y) * context.profile.coast_roughness
			contour += detail.get_noise_2d(x, y) * 0.08
			context.land[y * size + x] = int(contour > 0.0)

func _fit_coast(context: TerrainGenerationContext, cosine: float, sine: float, rx: float, ry: float, offset: Vector2, broad: FastNoiseLite, detail: FastNoiseLite) -> float:
	# Find a single radius scale that places the noisy contour inside the ring.
	# Resizing the ellipse preserves irregular coasts; clamping/fading by distance
	# to a rectangular map edge would create long, straight shoreline segments.
	var size = context.size
	var margin = context.profile.ocean_margin(size)
	var scale_squared = 1.0
	for y in range(size):
		var edge_row = y < margin or y >= size - margin
		for column in range(size if edge_row else margin * 2):
			var x = column if edge_row or column < margin else size - margin * 2 + column
			var dx = x - context.center.x - offset.x
			var dy = y - context.center.y - offset.y
			var nx = (dx * cosine + dy * sine) / rx
			var ny = (-dx * sine + dy * cosine) / ry
			var noisy_radius = 1.01 + broad.get_noise_2d(x, y) * context.profile.coast_roughness + detail.get_noise_2d(x, y) * 0.08
			if noisy_radius > 0.0:
				scale_squared = minf(scale_squared, (nx * nx + ny * ny) / noisy_radius)
	return sqrt(scale_squared)

func _ocean_margin(context: TerrainGenerationContext) -> void:
	# Keep this invariant after smoothing, waterways and the protected clearing.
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

func _waterways(context: TerrainGenerationContext) -> void:
	if context.size < 64:
		return
	var rng = context.random(21)
	if context.island_group_sites.is_empty() and rng.randf() < context.profile.river_probability:
		_river(context, rng)
	rng = context.random(22)
	if not context.island_sites.is_empty():
		_island_pools(context, rng)
		return
	var count = mini(48, roundi(context.size * context.size / 65536.0 * context.profile.pond_density * rng.randf_range(0.75, 3.25)))
	var outline = context.noise(23, 11.0)
	for _pond in range(count):
		for _attempt in range(24):
			var radius = rng.randf_range(3.5, 8.0) * clampf(context.size / 256.0, 0.6, 1.6)
			var pos = Vector2i(rng.randi_range(12, context.size - 13), rng.randi_range(12, context.size - 13))
			var margin = ceili(radius * 1.6) + 2
			if context.reserved(pos, margin + 3) or not _dry_disk(context, pos, margin):
				continue
			_pond(context, pos, radius, outline, rng)
			context.pond_count += 1
			break

func _island_pools(context: TerrainGenerationContext, rng: RandomNumberGenerator) -> void:
	if context.profile.pond_density == 0.0:
		return
	var outline = context.noise(23, 11.0)
	for site in context.island_sites:
		var count = clampi(roundi(site.cells / 8000.0 * context.profile.pond_density * rng.randf_range(0.8, 1.8)), 1, 4)
		for _pool in range(count):
			if context.pond_count >= 48:
				return
			for _attempt in range(24):
				var radius = rng.randf_range(2.5, 6.0) * clampf(context.size / 256.0, 0.6, 1.6)
				var margin = ceili(radius * 1.6) + 2
				if site.bounds.size.x < margin * 2 + 1 or site.bounds.size.y < margin * 2 + 1:
					continue
				var pos = Vector2i(rng.randi_range(site.bounds.position.x + margin, site.bounds.end.x - margin - 1), rng.randi_range(site.bounds.position.y + margin, site.bounds.end.y - margin - 1))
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

func _river(context: TerrainGenerationContext, rng: RandomNumberGenerator) -> void:
	var original = context.land.duplicate()
	for _attempt in range(12):
		var direction = Vector2.from_angle(rng.randf_range(0.0, TAU))
		var side = Vector2(-direction.y, direction.x)
		var source = Vector2(context.center) + direction * context.size * rng.randf_range(0.14, 0.26)
		if not _dry_disk(context, Vector2i(source), 5) or context.reserved(Vector2i(source), 8):
			continue
		var width = rng.randf_range(1.5, 2.8) * clampf(context.size / 256.0, 0.65, 1.8)
		var length = 0.0
		# Fit the curve to the actual coast so even a short stream gets bends.
		for distance in range(1, context.size):
			var cell = Vector2i(source + direction * distance)
			if not context.is_land(cell.x, cell.y):
				length = distance + width * 3.0
				break
		if length < 8.0:
			continue
		var bend = minf(context.size * 0.06, length * rng.randf_range(0.12, 0.2))
		var cycles = rng.randf_range(1.0, 1.6)
		context.stamp_water(source, width * 1.8)
		var sea_steps = 0
		for step in range(ceili(length * 1.5)):
			var t = step / (length * 1.5)
			var pos = source + direction * length * t + side * sin(t * TAU * cycles) * bend * sin(t * PI)
			var cell = Vector2i(pos)
			if cell.x < 1 or cell.y < 1 or cell.x >= context.size - 1 or cell.y >= context.size - 1:
				break
			sea_steps = sea_steps + 1 if original[cell.y * context.size + cell.x] == 0 else 0
			context.stamp_water(pos, width * (0.8 + t * 0.7))
			if sea_steps >= 6:
				break
		context.river_count += 1
		return

func _dry_disk(context: TerrainGenerationContext, pos: Vector2i, radius: int) -> bool:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if dx * dx + dy * dy <= radius * radius and not context.is_land(pos.x + dx, pos.y + dy):
				return false
	return true
