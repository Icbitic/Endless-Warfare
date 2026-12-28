class_name RuinPathsPass
extends GenerationStage

# Roads describe former traffic between real sites. A sparse spanning forest
# avoids inventing destinations or adding cycles just to fill empty ground.
const NEARBY_SITES = 4
const MAX_SITE_DISTANCE = 384.0
const GATE_ATTEMPTS = 4

func _init() -> void:
	super(&"paths", [&"ruins"])

func generate(run: TerrainGenerationRun) -> Dictionary:
	var world = run.world
	var context = run.context
	var counts = {"trails": 0, "cells": 0, "connections": [], "search_cells": 0}
	if context.ruins.size() < 2:
		return counts
	var gates: Array[Array] = []
	var parents = PackedInt32Array()
	for index in range(context.ruins.size()):
		gates.append([])
		parents.append(index)
	for exit in context.ruin_path_exits:
		gates[exit.site].append(exit)
	var planner = RoadRoutePlanner.new(world, context)
	for pair in _nearby_pairs(context.ruins, gates):
		if _root(parents, pair.a) == _root(parents, pair.b):
			continue
		var choices = _gate_pairs(gates[pair.a], gates[pair.b])
		for index in range(mini(GATE_ATTEMPTS, choices.size())):
			var choice: Dictionary = choices[index]
			var route = planner.plan_connection(choice.first, choice.second)
			if route.is_empty():
				continue
			var street = context.ruins[pair.a].get("village", false)
			var finish = context.ruin_plans[context.ruins[pair.a].blueprint].finish if street else 0
			var added = planner.paint(route, choice.first.tile if street else WorldTypes.Tile.DIRT_ROAD, finish)
			var bounds = Rect2i(route[0], Vector2i.ONE)
			for pos in route:
				bounds = bounds.expand(pos)
			counts.connections.append({"from": pair.a, "to": pair.b, "start": choice.first.position,
				"end": choice.second.position, "length": route.size() - 1, "cells": added, "bounds": bounds})
			counts.trails += 1
			counts.cells += added
			parents[_root(parents, pair.b)] = _root(parents, pair.a)
			break
	counts.search_cells = planner.search_cells
	return counts

func _nearby_pairs(sites: Array[Dictionary], gates: Array[Array]) -> Array[Dictionary]:
	var pairs: Dictionary = {}
	for first in range(sites.size()):
		if gates[first].is_empty():
			continue
		var nearby: Array[Dictionary] = []
		for second in range(sites.size()):
			if first == second or gates[second].is_empty():
				continue
			var distance = Vector2(sites[first].bounds.get_center()).distance_to(Vector2(sites[second].bounds.get_center()))
			if distance <= MAX_SITE_DISTANCE:
				nearby.append({"a": mini(first, second), "b": maxi(first, second), "distance": distance})
		nearby.sort_custom(_closer)
		for index in range(mini(NEARBY_SITES, nearby.size())):
			var pair: Dictionary = nearby[index]
			pairs[Vector2i(pair.a, pair.b)] = pair
	var result: Array[Dictionary] = []
	result.assign(pairs.values())
	result.sort_custom(_closer)
	return result

func _closer(first: Dictionary, second: Dictionary) -> bool:
	if not is_equal_approx(first.distance, second.distance):
		return first.distance < second.distance
	return first.a < second.a or (first.a == second.a and first.b < second.b)

func _gate_pairs(first: Array, second: Array) -> Array[Dictionary]:
	var pairs: Array[Dictionary] = []
	for start in first:
		for end in second:
			var delta = Vector2(end.position - start.position)
			var heading = delta.normalized()
			# Prefer doors facing the destination, retaining alternatives when an
			# obstacle blocks that approach. Gate coordinates resolve equal costs.
			var turns = 2.0 - heading.dot(Vector2(start.direction)) + heading.dot(Vector2(end.direction))
			pairs.append({"first": start, "second": end, "cost": delta.length() + turns * 16.0})
	pairs.sort_custom(func(a: Dictionary, b: Dictionary):
		if not is_equal_approx(a.cost, b.cost):
			return a.cost < b.cost
		return a.first.position < b.first.position or (a.first.position == b.first.position and a.second.position < b.second.position))
	return pairs

func _root(parents: PackedInt32Array, site: int) -> int:
	while parents[site] != site:
		site = parents[site]
	return site
