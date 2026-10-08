class_name OceanGeography
extends RefCounted

# Immutable generation geography, separate from future ownership and transport
# state. Numeric IDs refer to this saved layout; loading never rediscovers it.
const VERSION = 1
const MAX_ISLANDS = 1024

static func from_context(context: TerrainGenerationContext) -> Dictionary:
	var archipelagos = []
	var island_groups = []
	var islands = []
	for site in context.archipelago_sites:
		archipelagos.append({"id": site.id, "bounds": _rect(site.bounds), "island_groups": site.island_groups.duplicate()})
	for site in context.island_group_sites:
		var members = []
		for island in context.islands:
			if context.island_groups_by_id.get(island.id, -1) == site.id:
				members.append(island.id)
		island_groups.append({"id": site.id, "archipelago": site.archipelago, "bounds": _rect(site.bounds),
			"start": [site.center.x, site.center.y], "main_island": context.island_at(site.center), "islands": members})
	for site in context.islands:
		islands.append({"id": site.id, "island_group": context.island_groups_by_id.get(site.id, -1), "bounds": _rect(site.bounds), "cells": site.cells})
	return {"version": VERSION, "archipelagos": archipelagos, "island_groups": island_groups, "islands": islands}

static func valid(value: Variant, size: int) -> bool:
	if not value is Dictionary or value.size() != 4 or value.get("version") != VERSION:
		return false
	var arches: Variant = value.get("archipelagos")
	var groups: Variant = value.get("island_groups")
	var islands: Variant = value.get("islands")
	if not arches is Array or arches.is_empty() or arches.size() > OceanLayoutPass.MAX_ARCHIPELAGOS:
		return false
	if not groups is Array or groups.is_empty() or groups.size() > OceanLayoutPass.MAX_ARCHIPELAGOS * 4:
		return false
	if not islands is Array or islands.is_empty() or islands.size() > MAX_ISLANDS:
		return false
	var seen_groups = {}
	var seen_islands = {}
	for index in range(arches.size()):
		var arch: Variant = arches[index]
		if not arch is Dictionary or arch.size() != 3 or arch.get("id") != index or not _valid_rect(arch.get("bounds"), size):
			return false
		if not arch.get("island_groups") is Array or arch.island_groups.size() < 2 or arch.island_groups.size() > 4:
			return false
		for member in arch.island_groups:
			if not SaveService.integer(member, 0, groups.size() - 1) or seen_groups.has(int(member)):
				return false
			seen_groups[int(member)] = index
	if seen_groups.size() != groups.size():
		return false
	for index in range(groups.size()):
		var group: Variant = groups[index]
		if not group is Dictionary or group.size() != 6 or group.get("id") != index or not _valid_rect(group.get("bounds"), size):
			return false
		if group.get("archipelago") != seen_groups[index] or not SaveService.pair(group.get("start"), 0, size - 1, true):
			return false
		var bounds = _restore_rect(group.bounds)
		if not _restore_rect(arches[seen_groups[index]].bounds).encloses(bounds) or not bounds.has_point(Vector2i(group.start[0], group.start[1])):
			return false
		if not group.get("islands") is Array or group.islands.is_empty() or group.islands.size() > MAX_ISLANDS:
			return false
		if not SaveService.integer(group.get("main_island"), 0, islands.size() - 1) or group.main_island not in group.islands:
			return false
		for member in group.islands:
			if not SaveService.integer(member, 0, islands.size() - 1) or seen_islands.has(int(member)):
				return false
			seen_islands[int(member)] = index
	if seen_islands.size() != islands.size():
		return false
	var total = 0
	for index in range(islands.size()):
		var island: Variant = islands[index]
		if not island is Dictionary or island.size() != 4 or island.get("id") != index or island.get("island_group") != seen_islands[index] or not _valid_rect(island.get("bounds"), size):
			return false
		var bounds = _restore_rect(island.bounds)
		if not _restore_rect(groups[seen_islands[index]].bounds).encloses(bounds) or not SaveService.integer(island.get("cells"), 1, bounds.get_area()):
			return false
		total += int(island.cells)
	return total <= size * size

static func canonical(value: Dictionary) -> Dictionary:
	# Only call after valid(). JSON numbers become canonical integral records.
	var result = {"version": VERSION, "archipelagos": [], "island_groups": [], "islands": []}
	for arch in value.archipelagos:
		result.archipelagos.append({"id": int(arch.id), "bounds": _integers(arch.bounds), "island_groups": _integers(arch.island_groups)})
	for group in value.island_groups:
		result.island_groups.append({"id": int(group.id), "archipelago": int(group.archipelago), "bounds": _integers(group.bounds),
			"start": _integers(group.start), "main_island": int(group.main_island), "islands": _integers(group.islands)})
	for island in value.islands:
		result.islands.append({"id": int(island.id), "island_group": int(island.island_group), "bounds": _integers(island.bounds), "cells": int(island.cells)})
	return result

static func _valid_rect(value: Variant, size: int) -> bool:
	if not value is Array or value.size() != 4:
		return false
	for number in value:
		if not SaveService.integer(number, 0, size):
			return false
	return value[2] > 0 and value[3] > 0 and value[0] + value[2] <= size and value[1] + value[3] <= size

static func _rect(value: Rect2i) -> Array:
	return [value.position.x, value.position.y, value.size.x, value.size.y]

static func _restore_rect(value: Array) -> Rect2i:
	return Rect2i(value[0], value[1], value[2], value[3])

static func _integers(value: Array) -> Array:
	return value.map(func(number): return int(number))
