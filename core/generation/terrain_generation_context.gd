class_name TerrainGenerationContext
extends RefCounted

# Worker-owned scratch data. 1 means land here; it is not a saved tile handle.
const NEIGHBORS = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
var size: int
var seed_value: int
var profile: TerrainGenerationProfile
var center: Vector2i
var clearing_radius: int
var land = PackedByteArray()
var mainland = PackedByteArray()
var mainland_cells: int = 0
var land_cells: int = 0
var island_ids = PackedInt32Array()
var islands: Array[Dictionary] = []
var shores = PackedInt32Array()
var island_sites: Array[Dictionary] = []
var archipelago_sites: Array[Dictionary] = []
var island_group_sites: Array[Dictionary] = []
var starting_clearings: Array[Dictionary] = []
var island_groups_by_id: Dictionary[int, int] = {}
var ruins: Array[Dictionary] = []
var ruin_path_exits: Array[Dictionary] = []
var farms: Array[Dictionary] = []
var cultivated = PackedByteArray()
var river_count: int = 0
var pond_count: int = 0
var _habitat: TerrainHabitat
var _ocean_water = PackedByteArray()

func _init(size_value: int, seed_number: int, settings: TerrainGenerationProfile):
	size = size_value
	seed_value = seed_number
	profile = settings
	center = Vector2i(size / 2, size / 2)
	clearing_radius = settings.clearing_radius(size)
	land.resize(size * size)

func stage_seed(salt: int) -> int:
	return (seed_value + salt * 104729) % 2147483647

func random(salt: int) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = stage_seed(salt)
	return rng

func noise(salt: int, scale: float, octaves: int = 2) -> FastNoiseLite:
	var field = FastNoiseLite.new()
	field.seed = stage_seed(salt)
	field.frequency = 1.0 / scale
	field.fractal_octaves = octaves
	field.fractal_gain = 0.5
	return field

func habitat() -> TerrainHabitat:
	if _habitat == null:
		_habitat = TerrainHabitat.new(self)
	return _habitat

func ocean_water() -> PackedByteArray:
	if _ocean_water.is_empty():
		_ocean_water = BeachesPass.ocean_mask(self)
	return _ocean_water

func is_land(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < size and y < size and land[y * size + x] != 0

func reserved(pos: Vector2i, margin: int = 0) -> bool:
	if not starting_clearings.is_empty():
		for clearing in starting_clearings:
			if pos.distance_squared_to(clearing.center) <= (clearing.radius + margin) * (clearing.radius + margin):
				return true
		return false
	return pos.distance_squared_to(center) <= (clearing_radius + margin) * (clearing_radius + margin)

func stamp_water(pos: Vector2, radius: float) -> void:
	for y in range(maxi(1, floori(pos.y - radius)), mini(size - 1, ceili(pos.y + radius) + 1)):
		for x in range(maxi(1, floori(pos.x - radius)), mini(size - 1, ceili(pos.x + radius) + 1)):
			if Vector2(x, y).distance_squared_to(pos) <= radius * radius and not reserved(Vector2i(x, y), 2):
				land[y * size + x] = 0

func protect_start() -> void:
	var clearings: Array = starting_clearings if not starting_clearings.is_empty() else [{"center": center, "radius": clearing_radius}]
	for clearing in clearings:
		var origin: Vector2i = clearing.center
		var radius: int = clearing.radius
		for y in range(maxi(1, origin.y - radius), mini(size - 1, origin.y + radius + 1)):
			for x in range(maxi(1, origin.x - radius), mini(size - 1, origin.x + radius + 1)):
				if Vector2i(x, y).distance_squared_to(origin) <= radius * radius:
					land[y * size + x] = 1

func island_at(pos: Vector2i) -> int:
	return island_ids[pos.y * size + pos.x] if is_land(pos.x, pos.y) else -1

func find_islands() -> void:
	# The landscape can be revised while connecting islands or adding pools.
	# Ground-condition caches belong to the final mask, never an earlier pass.
	_habitat = null
	_ocean_water = PackedByteArray()
	mainland.resize(land.size())
	mainland.fill(0)
	mainland_cells = 0
	land_cells = 0
	islands.clear()
	shores.clear()
	island_ids.resize(land.size())
	island_ids.fill(-1)
	for first in range(land.size()):
		if land[first] == 0 or island_ids[first] >= 0:
			continue
		var id = islands.size()
		var queue = PackedInt32Array([first])
		island_ids[first] = id
		var bounds = Rect2i(Vector2i(first % size, first / size), Vector2i.ONE)
		var head = 0
		while head < queue.size():
			var cell = queue[head]
			head += 1
			var pos = Vector2i(cell % size, cell / size)
			bounds = bounds.expand(pos)
			var shore = false
			for step in NEIGHBORS:
				var neighbor = pos + step
				if not is_land(neighbor.x, neighbor.y):
					shore = true
					continue
				var next = neighbor.y * size + neighbor.x
				if island_ids[next] < 0:
					island_ids[next] = id
					queue.append(next)
			if shore:
				shores.append(cell)
		islands.append({"id": id, "bounds": bounds, "cells": queue.size()})
		land_cells += queue.size()
	var start_island = island_at(center)
	if start_island >= 0:
		mainland_cells = islands[start_island].cells
		for cell in range(island_ids.size()):
			mainland[cell] = int(island_ids[cell] == start_island)
	island_groups_by_id.clear()
	for island in islands:
		for island_group in island_group_sites:
			if island_group.bounds.encloses(island.bounds):
				island_groups_by_id[island.id] = island_group.id
				break
