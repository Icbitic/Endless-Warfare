class_name OceanLayoutPass
extends RefCounted

const MIN_SIZE = 512
const MAX_ARCHIPELAGOS = 32
const ISLAND_GROUP_GAP = BridgeCrossings.MAX_WATER_CELLS + 10
const SATELLITE_GAP = 5

func generate(context: TerrainGenerationContext) -> void:
	var plan = OceanLayoutPlan.create(context.size, context.seed_value, context.profile)
	context.archipelago_sites.assign(plan.archipelagos)
	for recipe in plan.island_groups:
		var local = group_context(recipe, context.profile)
		var offset: Vector2i = recipe.bounds.position
		for site in local.island_sites:
			var moved = site.duplicate(true)
			moved.center += offset
			moved.bounds.position += offset
			moved.island_group = recipe.id
			context.island_sites.append(moved)
		for y in range(local.size):
			for x in range(local.size):
				if local.is_land(x, y):
					context.land[(offset.y + y) * context.size + offset.x + x] = 1
		context.island_group_sites.append({"id": recipe.id, "archipelago": recipe.archipelago, "bounds": recipe.bounds, "center": recipe.center, "clearance": local.clearing_radius})
		context.starting_clearings.append({"center": recipe.center, "radius": local.clearing_radius})
	context.center = plan.start
	context.clearing_radius = context.profile.clearing_radius(context.size)

static func group_context(recipe: Dictionary, profile: TerrainGenerationProfile) -> TerrainGenerationContext:
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed)
	var context = TerrainGenerationContext.new(source.map_size, source.world_seed, profile)
	var radius: int = recipe.radius
	var rng = context.random(401)
	var rx = radius * rng.randf_range(0.72, 0.92)
	var ry = rx * rng.randf_range(0.56, 1.05)
	var contour: Dictionary
	for _attempt in range(5):
		contour = IslandContour.build(context, context.random(501), rx, ry, 0)
		if _fits_circle(contour, Vector2i.ZERO, radius * 0.88):
			break
		var reach = 0.0
		for point in contour.points:
			reach = maxf(reach, point.length())
		var fit = radius * 0.84 / reach
		rx *= fit
		ry *= fit
	_stamp(context, contour, context.center)
	context.clearing_radius = mini(profile.starting_clearance, maxi(4, floori(minf(rx, ry) * 0.28)))
	var satellites = clampi(roundi(rng.randf_range(0.0, 2.5) * profile.island_density), 0, 5)
	var distance = _distance(context)
	for satellite in range(satellites):
		var extent = maxf(4.0, radius * rng.randf_range(0.11, 0.23))
		var small = IslandContour.build(context, context.random(601 + satellite), extent, extent * rng.randf_range(0.65, 1.2), satellite + 1)
		for _attempt in range(80):
			var heading = Vector2.from_angle(rng.randf_range(0.0, TAU))
			var offset = Vector2i((heading * radius * rng.randf_range(0.5, 0.85)).round())
			if not _fits_circle(small, offset, radius * 0.9) or not _separated(context, distance, small, context.center + offset):
				continue
			_stamp(context, small, context.center + offset)
			distance = _distance(context)
			break
	return context

static func _fits_circle(contour: Dictionary, offset: Vector2i, radius: float) -> bool:
	for point in contour.points:
		if (point + Vector2(offset)).length_squared() > radius * radius:
			return false
	return true

static func _separated(context: TerrainGenerationContext, distance: PackedByteArray, contour: Dictionary, center: Vector2i) -> bool:
	for point in contour.points:
		var pos = center + Vector2i(point)
		if distance[pos.y * context.size + pos.x] < SATELLITE_GAP:
			return false
	return true

static func _distance(context: TerrainGenerationContext) -> PackedByteArray:
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var queue = PackedInt32Array()
	for cell in range(context.land.size()):
		if context.land[cell] != 0:
			distance[cell] = 0
			queue.append(cell)
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= SATELLITE_GAP:
			continue
		var point = Vector2i(cell % context.size, cell / context.size)
		for step in TerrainGenerationContext.NEIGHBORS:
			var next = point + step
			if next.x < 0 or next.y < 0 or next.x >= context.size or next.y >= context.size:
				continue
			var index = next.y * context.size + next.x
			if distance[index] == 255:
				distance[index] = distance[cell] + 1
				queue.append(index)
	return distance

static func _stamp(context: TerrainGenerationContext, contour: Dictionary, center: Vector2i) -> void:
	for point in contour.points:
		var pos = center + Vector2i(point)
		context.land[pos.y * context.size + pos.x] = 1
	context.island_sites.append({"center": center, "bounds": Rect2i(contour.bounds.position + center, contour.bounds.size), "cells": contour.points.size()})
