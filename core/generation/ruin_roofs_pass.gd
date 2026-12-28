class_name RuinRoofsPass
extends GenerationStage

const SHEETS = [WorldTypes.Tile.ROOF_PANEL,WorldTypes.Tile.ROOF_BROKEN_N,WorldTypes.Tile.ROOF_BROKEN_E,WorldTypes.Tile.ROOF_BROKEN_S,WorldTypes.Tile.ROOF_BROKEN_W]
const RAFTERS = [WorldTypes.Tile.ROOF_RAFTER_EW,WorldTypes.Tile.ROOF_RAFTER_NS,WorldTypes.Tile.ROOF_RAFTER_CROSS]
const CHIPPED = [4,2,1,3] # Missing neighbour: left, right, up, down.

func _init() -> void:
	super(&"roofs", [&"vegetation"])

func generate(run: TerrainGenerationRun) -> Dictionary:
	var result = {"sites":0,"panels":0,"covered_floor_cells":0,"bearing_caps":0,"rooms":0,"covered_rooms":0,"open_rooms":0,"edge_rooms":0,"collapsed_cells":0}
	if run.context.ruins.is_empty(): return result
	for site: Dictionary in run.context.ruins:
		if site.get("camp", false): continue
		var footprint: Dictionary[Vector2i,bool] = {}
		var partitions: Dictionary[Vector2i,bool] = {}
		var plan: Dictionary = run.context.ruin_plans.get(site.blueprint, {})
		if not plan.is_empty():
			var dimensions = Vector2i(plan.rows[0].length(),plan.rows.size())
			for y in range(dimensions.y):
				for x in range(dimensions.x):
					if plan.rows[y][x] not in ["#",".","+"]: continue
					var pos = site.bounds.position+RuinBlueprints.rotate_cell(Vector2i(x,y),dimensions,site.rotation)
					footprint[pos] = true
					if plan.rows[y][x] in ["#","+"]: partitions[pos] = true
		var seed_value = WorldTypes.coordinate_hash(site.bounds.position.x,site.bounds.position.y,run.context.stage_seed(73))
		var counts = decorate(run.world,site.bounds,seed_value,footprint,partitions,site.get("village",false) or site.get("outpost",false))
		result.sites += int(counts.panels > 0)
		for key in counts: result[key] += counts[key]
	return result

static func decorate(world: WorldData,bounds: Rect2i,seed_value: int,authored: Dictionary = {},partitions: Dictionary = {},village: bool = false) -> Dictionary:
	var footprint = authored.duplicate()
	var walls: Dictionary[Vector2i,bool] = {}
	var excluded: Dictionary[Vector2i,bool] = {}
	for y in range(bounds.position.y,bounds.end.y):
		for x in range(bounds.position.x,bounds.end.x):
			var pos = Vector2i(x,y)
			if world.get_cell(x,y,WorldTypes.Layer.WALL) == WorldTypes.Tile.WALL: walls[pos] = true
			if authored.is_empty() and (walls.has(pos) or world.has_cell(x,y,WorldTypes.Layer.FLOOR)): footprint[pos] = true
			if world.has_cell(x,y,WorldTypes.Layer.PLANT): excluded[pos] = true
	var layout = RuinRoofLayout.compose(footprint,partitions if not partitions.is_empty() else walls,walls,excluded,seed_value,village)
	var deck: Dictionary = layout.deck
	var result = {"panels":0,"covered_floor_cells":0,"bearing_caps":0}
	for key in ["rooms","covered_rooms","open_rooms","edge_rooms","collapsed_cells"]: result[key] = layout[key]
	for pos: Vector2i in deck:
		var shape = 0
		var key = WorldTypes.coordinate_hash(pos.x,pos.y,seed_value)
		if not village and key%3 == 0 and not walls.has(pos):
			var missing = []
			for index in range(TerrainGenerationContext.NEIGHBORS.size()):
				if not deck.has(pos+TerrainGenerationContext.NEIGHBORS[index]): missing.append(index)
			if not missing.is_empty(): shape = CHIPPED[missing[(key>>4)%missing.size()]]
		world.set_cell(pos.x,pos.y,WorldTypes.Layer.ROOF,SHEETS[shape])
		result.panels += 1
		result.covered_floor_cells += int(world.has_cell(pos.x,pos.y,WorldTypes.Layer.FLOOR))
		result.bearing_caps += int(walls.has(pos))
	return result
