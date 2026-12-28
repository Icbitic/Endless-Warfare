class_name RuinsPass
extends GenerationStage

const Plan = preload("res://core/generation/settlement_plan.gd")
const Network = preload("res://core/generation/settlement_network.gd")

func _init() -> void:
	super(&"ruins", [&"beaches"])

func generate(run: TerrainGenerationRun) -> Array[Dictionary]:
	var world = run.world
	var context = run.context
	if context.size < 96 or context.profile.ruin_density == 0.0 or context.profile.max_ruins == 0:
		return []
	if not world.content.has_flag(WorldTypes.Tile.LAND, ContentCatalog.Flag.SUPPORTS_OBJECTS) or not world.content.has_flag(WorldTypes.Tile.LAND, ContentCatalog.Flag.WALKABLE):
		return []
	var rng = context.random(31)
	var target = roundi(context.land_cells / 16000.0 * context.profile.ruin_density * rng.randf_range(0.8, 1.2))
	target = clampi(target, 1, context.profile.max_ruins)
	var islands = context.islands.filter(func(island): return island.cells >= 512)
	var start_island = context.island_at(context.center)
	islands.sort_custom(func(a, b):
		if a.id == start_island or b.id == start_island:
			return a.id == start_island
		return a.cells > b.cells)
	if not islands.is_empty():
		var itinerary = Network.itinerary(context, target)
		for choices in itinerary:
			var fit = Network.best_fit(run, islands.front(), choices, _valid_site, itinerary.size() > 1)
			if fit.is_empty(): break
			_place(run, fit.plan, fit.area, fit.rotation, fit, rng)
	return context.ruins.duplicate(true)

func _place(run: TerrainGenerationRun, blueprint: Dictionary, area: Rect2i, rotation: int, landing: Dictionary, rng: RandomNumberGenerator) -> void:
	var context = run.context
	var road = -1
	if not context.ruin_path_exits.is_empty():
		road = context.ruin_path_exits.front().tile
	var exits = _stamp(run.world, blueprint, area, rotation, rng, road)
	for exit in exits:
		exit.site = context.ruins.size()
	context.ruin_path_exits.append_array(exits)
	var site = {"blueprint": blueprint.id, "bounds": area, "rotation": rotation, "island": context.island_at(area.position)}
	if landing.has("landing"): site.landing = landing.landing
	if blueprint.get("village", false): site.village = true
	if blueprint.get("outpost", false): site.outpost = true
	if blueprint.get("camp", false): site.camp = true
	context.ruin_plans[blueprint.id] = blueprint
	context.ruins.append(site)

func _valid_site(context: TerrainGenerationContext, area: Rect2i) -> bool:
	# Blocks in a town share a street.
	var clearance = 3
	for site in context.ruins:
		if site.has("landing") and area.grow(clearance).has_point(site.landing): return false
		if area.grow(clearance).intersects(site.bounds.grow(clearance)):
			return false
	var buffer = area.grow(3)
	if not Rect2i(0, 0, context.size, context.size).encloses(buffer): return false
	var nearest = context.center.clamp(buffer.position, buffer.end - Vector2i.ONE)
	if context.reserved(nearest, 8): return false
	for y in range(buffer.position.y, buffer.end.y):
		var start = y * context.size + buffer.position.x
		if context.land.slice(start, start + buffer.size.x).has(0): return false
	return true

func _stamp(world: WorldData, blueprint: Dictionary, area: Rect2i, rotation: int, rng: RandomNumberGenerator, path_tile: int = -1) -> Array[Dictionary]:
	var exits: Array[Dictionary] = []
	var rows: Array = blueprint.rows
	var width: int = rows[0].length()
	var height = rows.size()
	var range_values: Array = blueprint.get("wall_decay", [0.22, 0.42])
	var decay = rng.randf_range(range_values[0], range_values[1])
	var floor_loss: float = blueprint.get("floor_loss", decay * 0.8)
	var damage = _damage(rows, decay, floor_loss, rng)
	var style: int = blueprint.get("finish", 0)
	var decoration = Plan.dress(blueprint, damage, world.world_seed, rotation) if style else {}
	var exposed: Dictionary[Vector2i, bool] = {}
	for gap in [damage.walls, damage.floors]:
		for at: Vector2i in gap:
			if style:
				for step in TerrainGenerationContext.NEIGHBORS: exposed[at + step] = true
			else:
				for dy in range(-2, 3):
					for dx in range(-2, 3):
						if dx * dx + dy * dy <= 5: exposed[at + Vector2i(dx, dy)] = true
	if path_tile == -1:
		path_tile = WorldTypes.Tile.DIRT_ROAD if rng.randf() < 0.7 else WorldTypes.Tile.STONE_ROAD
	for y in range(height):
		for x in range(width):
			var offset = RuinBlueprints.rotate_cell(Vector2i(x, y), Vector2i(width, height), rotation)
			var pos = area.position + offset
			var mark: String = rows[y][x]
			var local = Vector2i(x, y)
			match mark:
				"#":
					if not damage.walls.has(local):
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
				".", "+":
					if mark == "+" or not damage.floors.has(local):
						# Mostly intact floors keep rooms readable; damage is occasional wear.
						var wear = rng.randf()
						var tile = WorldTypes.Tile.CLEAN_FLOOR
						var worn = exposed.has(local)
						var patch = WorldTypes.coordinate_hash(WorldTypes.floor_div(pos.x,4),WorldTypes.floor_div(pos.y,4),world.world_seed+31279)
						var rate = (.26 if patch%3 != 0 else .06) if worn else .004
						if wear >= 1.0-rate:
							tile = WorldTypes.Tile.CRACKED_FLOOR2 if wear > .985 and worn else WorldTypes.Tile.CRACKED_FLOOR
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.FLOOR, tile)
				"=":
					if not damage.fences.has(local):
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
				":":
					# Keep the centerline connected; wear comes from the road artwork.
					world.set_cell(pos.x, pos.y, WorldTypes.Layer.PATH, path_tile)
					var direction = _outward(Vector2i(x, y), Vector2i(width, height))
					if direction != Vector2i.ZERO:
						var next = RuinBlueprints.rotate_cell(Vector2i(x, y) + direction, Vector2i(width, height), rotation)
						exits.append({"position": pos, "direction": next - offset, "tile": path_tile})
			if style:
				var fixture: int = decoration.items.get(local, 0)
				if mark in ["#", ".", "+", ":", "="] or fixture:
					var coords = WorldData.chunk_at(pos)
					var index = pos - coords * WorldTypes.CHUNK_SIZE
					var finish: int = decoration.materials.get(local, style)
					world.chunks[coords].decorate(index.y * WorldTypes.CHUNK_SIZE + index.x, finish, fixture)
	return exits

func _damage(rows: Array, decay: float, floor_loss: float, rng: RandomNumberGenerator) -> Dictionary:
	if decay == 0.0 and floor_loss == 0.0:
		return {"walls": {}, "floors": {}, "fences": {}}
	var walls: Array[Vector2i] = []
	var floors: Array[Vector2i] = []
	var fences: Array[Vector2i] = []
	for y in range(rows.size()):
		for x in range(rows[y].length()):
			match rows[y][x]:
				"#": walls.append(Vector2i(x, y))
				".": floors.append(Vector2i(x, y))
				"=": fences.append(Vector2i(x, y))
	var collapsed = _clustered_loss(walls, roundi(walls.size() * decay), rng, 1.4, 3.2)
	# Floor loss starts near collapsed masonry; occasional interior patches remain
	# possible. Door markers never enter this mask, so access survives every seed.
	var nearby: Array[Vector2i] = []
	for pos in floors:
		for step in TerrainGenerationContext.NEIGHBORS:
			if collapsed.has(pos + step):
				nearby.append(pos)
				break
	return {"walls": collapsed,
		"floors": _clustered_loss(floors, roundi(floors.size() * floor_loss), rng, 1.1, 2.1, nearby),
		"fences": _clustered_loss(fences, roundi(fences.size() * minf(0.4, decay * 1.4)), rng, 1.1, 2.1)}

func _clustered_loss(cells: Array[Vector2i], target: int, rng: RandomNumberGenerator, minimum: float, maximum: float, preferred: Array[Vector2i] = []) -> Dictionary:
	var missing: Dictionary[Vector2i, bool] = {}
	if target <= 0 or cells.is_empty():
		return missing
	var available: Dictionary[Vector2i, bool] = {}
	for pos in cells:
		available[pos] = true
	for attempt in range(mini(256, target * 4 + 16)):
		if missing.size() >= target:
			break
		var anchors = preferred if not preferred.is_empty() and attempt % 3 != 2 else cells
		var center: Vector2i = anchors[rng.randi_range(0, anchors.size() - 1)]
		var radius = rng.randf_range(minimum, maximum)
		var visited: Dictionary[Vector2i, bool] = {center: true}
		var patch: Array[Vector2i] = [center]
		var head = 0
		while head < patch.size():
			var current = patch[head]
			head += 1
			for step in TerrainGenerationContext.NEIGHBORS:
				var next = current + step
				if not visited.has(next) and available.has(next) and Vector2(next - center).length_squared() <= radius * radius:
					visited[next] = true
					patch.append(next)
		# Keep whole connected sections; don't turn the last patch into random holes.
		if patch.size() >= 2:
			for pos in patch:
				missing[pos] = true
	return missing

func _outward(pos: Vector2i, dimensions: Vector2i) -> Vector2i:
	if pos.x == 0:
		return Vector2i.LEFT
	if pos.x == dimensions.x - 1:
		return Vector2i.RIGHT
	if pos.y == 0:
		return Vector2i.UP
	if pos.y == dimensions.y - 1:
		return Vector2i.DOWN
	return Vector2i.ZERO
