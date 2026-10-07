class_name ArchipelagoPass
extends RefCounted

# Stamp complete independent coastlines into the sea. Placement rejects a
# whole island if it touches another coast; it never cuts an existing landmass.
const MAX_ATTEMPTS = 64
const MAX_ISLANDS = 8
const MIN_COAST_DISTANCE = 4
const MAX_COAST_DISTANCE = 11

func generate(context: TerrainGenerationContext) -> void:
	var rng = context.random(15)
	var main = _shape(context, rng, context.size * rng.randf_range(0.25, 0.27), context.size * rng.randf_range(0.23, 0.26), 0)
	_stamp(context, main, context.center)
	var target = clampi(roundi(3.0 * context.profile.island_density), 1, MAX_ISLANDS - 1)
	var first_corner = rng.randi_range(0, 3)
	for index in range(target):
		var radius = context.size * rng.randf_range(0.085, 0.12)
		var shape = _shape(context, rng, radius, radius * rng.randf_range(0.8, 1.2), index + 1)
		var distance = _coast_distance(context)
		for attempt in range(MAX_ATTEMPTS):
			var corner = (first_corner + index + attempt / 16) % 4
			var angle = (corner + 0.5) * PI * 0.5 + rng.randf_range(-0.22, 0.22)
			var center = context.center + Vector2i((Vector2.from_angle(angle) * context.size * rng.randf_range(0.35, 0.44)).round())
			if _fits(context, shape, center, distance):
				_stamp(context, shape, center)
				break

func _shape(context: TerrainGenerationContext, rng: RandomNumberGenerator, rx: float, ry: float, index: int) -> Dictionary:
	var angle = rng.randf_range(0.0, TAU)
	var cosine = cos(angle)
	var sine = sin(angle)
	var broad = context.noise(101 + index * 2, maxf(12.0, maxf(rx, ry)), 3)
	var detail = context.noise(102 + index * 2, maxf(6.0, context.size / 24.0))
	var radius = ceili(maxf(rx, ry) * 1.4)
	var points = PackedVector2Array()
	var bounds = Rect2i(Vector2i.ZERO, Vector2i.ONE)
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var nx = (x * cosine + y * sine) / rx
			var ny = (-x * sine + y * cosine) / ry
			var contour = 1.0 - nx * nx - ny * ny
			contour += broad.get_noise_2d(x, y) * context.profile.coast_roughness
			contour += detail.get_noise_2d(x, y) * 0.1
			if contour > 0.0:
				points.append(Vector2(x, y))
				bounds = bounds.expand(Vector2i(x, y))
	return {"points": points, "bounds": bounds}

func _fits(context: TerrainGenerationContext, shape: Dictionary, center: Vector2i, distance: PackedByteArray) -> bool:
	var margin = context.profile.ocean_margin(context.size) + 1
	var permitted = Rect2i(Vector2i.ONE * margin, Vector2i.ONE * (context.size - margin * 2))
	var bounds = Rect2i(shape.bounds.position + center, shape.bounds.size)
	if not permitted.encloses(bounds):
		return false
	var closest = 255
	for point in shape.points:
		var pos = center + Vector2i(point)
		var steps = distance[pos.y * context.size + pos.x]
		if steps < MIN_COAST_DISTANCE:
			return false
		closest = mini(closest, steps)
	return closest <= MAX_COAST_DISTANCE

func _stamp(context: TerrainGenerationContext, shape: Dictionary, center: Vector2i) -> void:
	for point in shape.points:
		var pos = center + Vector2i(point)
		context.land[pos.y * context.size + pos.x] = 1
	context.island_sites.append({"center": center, "bounds": Rect2i(shape.bounds.position + center, shape.bounds.size), "cells": shape.points.size()})

func _coast_distance(context: TerrainGenerationContext) -> PackedByteArray:
	# Bounded distance through water lets candidate islands sit near bridgeable
	# gaps while retaining their complete authored-by-noise coast contours.
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var queue = PackedInt32Array()
	for cell in range(context.land.size()):
		if context.land[cell] == 0:
			continue
		distance[cell] = 0
		var pos = Vector2i(cell % context.size, cell / context.size)
		for offset in TerrainGenerationContext.NEIGHBORS:
			if not context.is_land(pos.x + offset.x, pos.y + offset.y):
				queue.append(cell)
				break
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= MAX_COAST_DISTANCE + 1:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		for offset in TerrainGenerationContext.NEIGHBORS:
			var next = pos + offset
			if next.x < 0 or next.y < 0 or next.x >= context.size or next.y >= context.size:
				continue
			var index = next.y * context.size + next.x
			if distance[index] == 255:
				distance[index] = distance[cell] + 1
				queue.append(index)
	return distance
