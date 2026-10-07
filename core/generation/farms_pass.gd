class_name FarmsPass
extends RefCounted

# Former cultivation belongs beside a settlement, with a complete access route.
# The pass owns only cell data; crop growth and production are not simulated.
const MAX_FARMS = 128
const SITE_ATTEMPTS = 64
const MAX_ACCESS_LENGTH = 72
const ROW_TILES = [WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS, -1]

func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"sites": [], "soil_cells": 0, "crop_cells": 0, "fence_cells": 0, "access_cells": 0, "search_cells": 0}
	if context.profile.farm_density == 0.0 or context.ruins.is_empty():
		return counts
	if not world.content.flag(WorldTypes.Tile.LAND, "supports_objects") or world.content.flag(WorldTypes.Tile.TILLED_SOIL, "blocks_movement"):
		return counts
	var rng = context.random(51)
	var target = mini(MAX_FARMS, maxi(1, roundi(context.ruins.size() * context.profile.farm_density)))
	var planner = RoadRoutePlanner.new(world, context)
	context.cultivated.resize(context.land.size())
	for index in range(target):
		var site = index % context.ruins.size()
		var gates = context.ruin_path_exits.filter(func(exit): return exit.site == site)
		if gates.is_empty():
			continue
		for attempt in range(SITE_ATTEMPTS):
			var dimensions = Vector2i(rng.randi_range(18, 26), rng.randi_range(12, 17)) if attempt < 32 else Vector2i(rng.randi_range(12, 18), rng.randi_range(9, 12))
			var area = _candidate(context.ruins[site].bounds, dimensions, attempt % 4, rng)
			var layout = FarmLayouts.compose(dimensions, (index + attempt + context.seed_value) % FarmLayouts.NAMES.size())
			if not _valid_site(world, context, area, layout, context.ruins[site].island):
				continue
			var choices: Array[Dictionary] = []
			for source in gates:
				var gate = FarmLayouts.gate(layout, source.position - area.position)
				if gate.is_empty():
					continue
				gate.position += area.position
				choices.append({"source": source, "gate": gate, "distance": Vector2(source.position).distance_squared_to(Vector2(gate.position))})
			choices.sort_custom(func(a, b): return a.distance < b.distance)
			var accepted = false
			for choice in choices.slice(0, 2):
				var local_gate = {"position": choice.gate.position - area.position, "direction": choice.gate.direction}
				var cultivation = FarmLayouts.cultivation(layout, local_gate)
				if cultivation.beds.is_empty():
					continue
				var route = planner.plan_connection(choice.source, choice.gate)
				if route.is_empty() or route.size() > MAX_ACCESS_LENGTH or not planner.last_bridges.is_empty():
					continue
				if route.any(func(pos): return layout.mask.has(pos - area.position) and pos != choice.gate.position):
					continue
				var added = planner.paint(route)
				var farm = _stamp(world, context, area, choice.gate, site, rng, layout, cultivation)
				farm.source = choice.source.position
				farm.access = route.duplicate()
				farm.access_cells = added
				context.farms.append(farm)
				planner.reserve(area)
				counts.soil_cells += farm.soil_cells
				counts.crop_cells += farm.crop_cells
				counts.fence_cells += farm.fence_cells
				counts.access_cells += added
				accepted = true
				break
			if accepted:
				break
	counts.sites = context.farms.duplicate(true)
	counts.search_cells = planner.search_cells
	return counts

func _candidate(site: Rect2i, dimensions: Vector2i, side: int, rng: RandomNumberGenerator) -> Rect2i:
	var center = site.get_center()
	var offset = rng.randi_range(-12, 12)
	var gap = rng.randi_range(6, 14)
	match side:
		0: return Rect2i(site.position.x - gap - dimensions.x, center.y - dimensions.y / 2 + offset, dimensions.x, dimensions.y)
		1: return Rect2i(site.end.x + gap, center.y - dimensions.y / 2 + offset, dimensions.x, dimensions.y)
		2: return Rect2i(center.x - dimensions.x / 2 + offset, site.position.y - gap - dimensions.y, dimensions.x, dimensions.y)
		_: return Rect2i(center.x - dimensions.x / 2 + offset, site.end.y + gap, dimensions.x, dimensions.y)

func _valid_site(world: WorldData, context: TerrainGenerationContext, area: Rect2i, layout: Dictionary, island: int) -> bool:
	if not Rect2i(0, 0, context.size, context.size).encloses(area.grow(2)):
		return false
	for ruin in context.ruins:
		if area.grow(3).intersects(ruin.bounds):
			return false
	for farm in context.farms:
		if area.grow(4).intersects(farm.bounds):
			return false
	var checked: Dictionary[Vector2i, bool] = {}
	for local in layout.footprint:
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var pos: Vector2i = area.position + local + Vector2i(dx, dy)
				if checked.has(pos):
					continue
				checked[pos] = true
				if context.reserved(pos, 8) or context.island_at(pos) != island:
					return false
				var ground = world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN)
				if ground in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]:
					return false
				if not world.content.flag(ground, "supports_objects") or not world.content.flag(ground, "walkable"):
					return false
				for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT + 1):
					if world.has_cell(pos.x, pos.y, layer):
						return false
	return true

func _stamp(world: WorldData, context: TerrainGenerationContext, area: Rect2i, gate: Dictionary, site: int, rng: RandomNumberGenerator, layout: Dictionary, cultivation: Dictionary) -> Dictionary:
	var result = {"site": site, "island": context.island_at(gate.position), "bounds": area, "shape": layout.shape, "gate": gate.position, "direction": gate.direction, "footprint": [], "gates": [], "rows": [], "soil_cells": 0, "crop_cells": 0, "fence_cells": 0}
	for local in layout.footprint:
		var pos: Vector2i = area.position + local
		context.cultivated[pos.y * context.size + pos.x] = 1
		result.footprint.append(pos)
	for opening in cultivation.gates:
		result.gates.append(area.position + opening)
	# Short connected gaps represent collapsed sections, rather than individual
	# missing posts scattered all around an otherwise identical rectangle.
	var missing: Dictionary[Vector2i, bool] = {}
	for _break in range(rng.randi_range(0, 2)):
		var index = rng.randi_range(0, layout.outline.size() - 1)
		for step in range(rng.randi_range(1, 2)):
			missing[layout.outline[(index + step) % layout.outline.size()]] = true
	for local in cultivation.fences:
		if missing.has(local):
			continue
		var pos: Vector2i = area.position + local
		world.set_cell(pos.x, pos.y, WorldTypes.Layer.FENCE, WorldTypes.Tile.WOODDEN_FENCE)
		result.fence_cells += 1
	var phase = rng.randi_range(0, 2)
	for bounds in cultivation.beds:
		var row: Rect2i = Rect2i(area.position + bounds.position, bounds.size)
		var stage: int = ROW_TILES[(result.rows.size() + phase) % ROW_TILES.size()]
		result.rows.append({"bounds": row, "crop": stage})
		var gap_start = rng.randi_range(1, maxi(1, row.size.x - 2)) if rng.randf() < 0.35 else -10
		var gap_length = rng.randi_range(1, 2)
		for x in range(row.position.x, row.end.x):
			world.set_cell(x, row.position.y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
			result.soil_cells += 1
			var harvested = x - row.position.x >= gap_start and x - row.position.x < gap_start + gap_length
			if stage >= 0 and not harvested and not world.content.flag(stage, "blocks_movement"):
				world.set_cell(x, row.position.y, WorldTypes.Layer.PLANT, stage)
				result.crop_cells += 1
	return result
