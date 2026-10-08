class_name BridgeCrossings
extends RefCounted

# Geography offers crossings; the road planner chooses and paints them only
# when a complete connection between two real sites needs them.
const MAX_WATER_CELLS = 12
const ALTERNATIVES = 3
const MAX_HOPS = 8
const LANDING_RUN = 3
var _context: TerrainGenerationContext
var _world: WorldData
var _pairs: Dictionary[Vector2i, Array] = {}

func _init(world: WorldData, context: TerrainGenerationContext):
	_world = world
	_context = context
	if not world.content.flag(WorldTypes.Tile.BRIDGE, "spans_water") or not world.content.flag(WorldTypes.Tile.BRIDGE, "walkable") or not world.content.flag(WorldTypes.Tile.WATER, "supports_bridges"):
		return
	for cell in context.shores:
		var start = Vector2i(cell % context.size, cell / context.size)
		var from = context.island_at(start)
		if context.islands[from].cells < 128:
			continue
		for direction in [Vector2i.RIGHT, Vector2i.DOWN]:
			if context.is_land(start.x + direction.x, start.y + direction.y):
				continue
			for length in range(2, MAX_WATER_CELLS + 2):
				var end = start + direction * length
				if not world.contains(end):
					break
				if not context.is_land(end.x, end.y):
					continue
				var to = context.island_at(end)
				if not context.island_group_sites.is_empty() and context.island_groups_by_id.get(from, -1) != context.island_groups_by_id.get(to, -2):
					break
				if from != to and context.islands[to].cells >= 128 and _landing(start, -direction) and _landing(end, direction):
					var key = Vector2i(mini(from, to), maxi(from, to))
					if not _pairs.has(key):
						_pairs[key] = []
					_pairs[key].append({"from": from, "to": to, "start": start, "end": end, "direction": direction, "water_cells": length - 1})
				break

func _landing(bank: Vector2i, inward: Vector2i) -> bool:
	for index in range(LANDING_RUN + 1):
		var pos = bank + inward * index
		if not _context.is_land(pos.x, pos.y) or _context.reserved(pos, 8):
			return false
		if index > 0:
			for offset in TerrainGenerationContext.NEIGHBORS:
				if not _context.is_land(pos.x + offset.x, pos.y + offset.y):
					return false
	return true

func chains(start: Vector2i, end: Vector2i) -> Array[Array]:
	var first = _context.island_at(start)
	var last = _context.island_at(end)
	var distances = {first: 0.0}
	var previous: Dictionary[int, int] = {}
	var visited: Dictionary[int, bool] = {}
	# Dijkstra over dry islands, not every water cell. Only surveyed straight,
	# bank-to-bank spans are edges; a route cannot wander or turn in the sea.
	while true:
		var current = -1
		var cost = INF
		for island in distances:
			if not visited.has(island) and (distances[island] < cost or (distances[island] == cost and island < current)):
				current = island
				cost = distances[island]
		if current < 0 or current == last:
			break
		visited[current] = true
		for pair in _pairs:
			if current != pair.x and current != pair.y:
				continue
			var next = pair.y if current == pair.x else pair.x
			var edge = INF
			for span in _pairs[pair]:
				edge = minf(edge, _score(span, start, end))
			if cost + edge < distances.get(next, INF):
				distances[next] = cost + edge
				previous[next] = current
	if not distances.has(last):
		return []
	var islands: Array[int] = [last]
	while islands[-1] != first:
		islands.append(previous[islands[-1]])
		if islands.size() > MAX_HOPS + 1:
			return []
	islands.reverse()
	var choices: Array[Array] = []
	for index in range(islands.size() - 1):
		var key = Vector2i(mini(islands[index], islands[index + 1]), maxi(islands[index], islands[index + 1]))
		var options: Array = _pairs[key].duplicate()
		options.sort_custom(func(a, b):
			var first_score = _score(a, start, end)
			var second_score = _score(b, start, end)
			return first_score < second_score if not is_equal_approx(first_score, second_score) else a.start < b.start)
		choices.append(options)
	var result: Array[Array] = []
	for rank in range(ALTERNATIVES):
		var chain: Array[Dictionary] = []
		for index in range(choices.size()):
			var span: Dictionary = choices[index][mini(rank, choices[index].size() - 1)].duplicate()
			if span.from != islands[index]:
				var swap: Vector2i = span.start
				span.start = span.end
				span.end = swap
				span.direction = -span.direction
				span.from = islands[index]
				span.to = islands[index + 1]
			chain.append(span)
		result.append(chain)
	return result

func _score(span: Dictionary, start: Vector2i, end: Vector2i) -> float:
	var center = (Vector2(span.start) + Vector2(span.end)) * 0.5
	var delta = Vector2(end - start)
	var t = clampf((center - Vector2(start)).dot(delta) / maxf(1.0, delta.length_squared()), 0.0, 1.0)
	var distance = center.distance_to(Vector2(start) + delta * t)
	var reused = _world.get_cell(span.start.x, span.start.y, WorldTypes.Layer.PATH) == WorldTypes.Tile.BRIDGE
	return 24.0 + span.water_cells * 6.0 + distance * 0.75 - (16.0 if reused else 0.0)
