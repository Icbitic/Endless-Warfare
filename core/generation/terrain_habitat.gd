class_name TerrainHabitat
extends RefCounted

# Disposable, worker-owned ground conditions for one complete land feature.
# Soil and vegetation share moisture; only boundary-connected water exposes
# plants to the coast. Enclosed pools retain their own sheltered banks.
const WATER_REACH = 10
const COAST_REACH = 12
var water_distance = PackedByteArray()
var coast_distance = PackedByteArray()
var wet_cells = PackedInt32Array()
var moisture = PackedFloat64Array()

func _init(context: TerrainGenerationContext):
	var water = _distance(context, PackedByteArray(), WATER_REACH)
	water_distance = water.distance
	wet_cells = water.cells
	coast_distance = _distance(context, context.ocean_water(), COAST_REACH).distance
	moisture.resize(context.land.size())
	var patches = context.noise(24, 28.0, 3)
	var detail = context.noise(25, 7.0)
	for cell in range(context.land.size()):
		if context.land[cell] == 0:
			continue
		var x = cell % context.size
		var y = cell / context.size
		var bank = maxf(0.0, 1.0 - float(water_distance[cell]) / WATER_REACH)
		# Keep the soil pass's original expression and precision: changing plant
		# suitability must not repaint the terrain beneath it.
		moisture[cell] = patches.get_noise_2d(x, y) + detail.get_noise_2d(x, y) * 0.08 + bank * 0.35

static func _distance(context: TerrainGenerationContext, ocean: PackedByteArray, reach: int) -> Dictionary:
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var queue = PackedInt32Array()
	var offsets = PackedInt32Array([-1, 1, -context.size, context.size])
	for y in range(1, context.size - 1):
		for x in range(1, context.size - 1):
			var cell = y * context.size + x
			if context.land[cell] == 0:
				continue
			for offset in offsets:
				var water = context.land[cell + offset] == 0 if ocean.is_empty() else ocean[cell + offset] != 0
				if water:
					distance[cell] = 0
					queue.append(cell)
					break
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= reach:
			continue
		for offset in offsets:
			var next = cell + offset
			# Landscape generation guarantees an outside water ring. Propagation
			# stays on land, so neither array edges nor pools can become shortcuts.
			if context.land[next] != 0 and distance[next] == 255:
				distance[next] = distance[cell] + 1
				queue.append(next)
	return {"distance": distance, "cells": queue}

func vegetation_weights(cell: int, ground: int) -> Vector2:
	var damp = smoothstep(-0.25, 0.3, moisture[cell])
	var coastal = 1.0 - smoothstep(1.0, 9.0, float(coast_distance[cell]))
	var firmness = smoothstep(0.5, 6.0, float(water_distance[cell]))
	if ground == WorldTypes.Tile.MUD:
		var saturated = smoothstep(0.22, 0.65, moisture[cell])
		var trees = lerpf(0.10, 0.42, firmness) * lerpf(1.0, 0.35, saturated) * (1.0 - coastal * 0.94)
		var bushes = lerpf(0.25, 0.95, firmness) * lerpf(1.0, 0.45, saturated) * (1.0 - coastal * 0.85)
		# Ordinary tree sprites represent dry-ground woodland, not mangroves.
		# Exposed wet margins remain open without inventing wetland species.
		if water_distance[cell] <= 1:
			trees = 0.0
		return Vector2(trees, bushes)
	return Vector2(lerpf(0.65, 1.12, damp) * lerpf(0.4, 1.0, firmness) * (1.0 - coastal * 0.85),
		lerpf(0.65, 1.25, damp) * (1.0 - coastal * 0.6))
