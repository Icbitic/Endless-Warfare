class_name RuinsPass
extends RefCounted

func generate(world: WorldData, context: TerrainGenerationContext) -> void:
	if context.size < 96 or context.profile.ruin_density == 0.0 or context.profile.max_ruins == 0:
		return
	if not world.content.flag(WorldTypes.Tile.LAND, "supports_objects") or not world.content.flag(WorldTypes.Tile.LAND, "walkable"):
		return
	var rng = context.random(31)
	var target = roundi(context.land_cells / 16000.0 * context.profile.ruin_density * rng.randf_range(0.8, 1.2))
	target = clampi(target, 1, context.profile.max_ruins)
	var large = RuinBlueprints.large(context.seed_value) if context.size >= 192 else []
	var small = RuinBlueprints.small(context.seed_value)
	var islands = context.islands.filter(func(island): return island.cells >= 512)
	if context.size >= 192 and context.profile.island_density > 0.0 and islands.size() >= 2:
		target = mini(context.profile.max_ruins, maxi(2, target))
	var start_island = context.island_at(context.center)
	islands.sort_custom(func(a, b):
		if a.id == start_island or b.id == start_island:
			return a.id == start_island
		return a.cells > b.cells)
	for _site in range(target):
		# Prefer a landmark on the first site, with occasional larger later sites.
		# Small layouts remain a fallback when the dry footprint cannot fit.
		var regions = islands.filter(func(island): return not context.ruins.any(func(site): return site.island == island.id))
		if _site == 0 and not islands.is_empty():
			regions = [islands[0]]
		elif regions.is_empty():
			regions = islands
		var room_for_landmark = regions.is_empty() or regions[0].cells >= 4500
		var prefer_large = not large.is_empty() and (_site == 0 or rng.randf() < 0.4 and room_for_landmark)
		var used = context.ruins.map(func(site): return site.blueprint)
		var large_choices = large.filter(func(plan): return plan.id not in used)
		var small_choices = small.filter(func(plan): return plan.id not in used)
		if large_choices.is_empty():
			large_choices = large
		if small_choices.is_empty():
			small_choices = small
		for _attempt in range(96):
			var pool: Array = large_choices if prefer_large and _attempt < 72 else small_choices
			var blueprint: Dictionary = pool[rng.randi_range(0, pool.size() - 1)]
			var rotation = rng.randi_range(0, 3)
			var dimensions = Vector2i(blueprint.rows[0].length(), blueprint.rows.size())
			if rotation % 2 == 1:
				dimensions = Vector2i(dimensions.y, dimensions.x)
			# Spread sites over substantial islands before adding more to one island.
			var region = Rect2i(6, 6, context.size - 12, context.size - 12)
			if not regions.is_empty():
				# Spend half the bounded budget on the preferred island, then try
				# other unused islands rather than omitting the site altogether.
				var choice = 0 if _attempt < 48 else (1 + (_attempt - 48) / 16) % regions.size()
				region = regions[choice].bounds
			if region.size.x < dimensions.x + 6 or region.size.y < dimensions.y + 6:
				continue
			var origin = Vector2i(rng.randi_range(region.position.x + 3, region.end.x - dimensions.x - 3), rng.randi_range(region.position.y + 3, region.end.y - dimensions.y - 3))
			var area = Rect2i(origin, dimensions)
			if not _valid_site(context, area):
				continue
			var exits = _stamp(world, blueprint, area, rotation, rng)
			for exit in exits:
				exit.site = context.ruins.size()
			context.ruin_path_exits.append_array(exits)
			context.ruins.append({"blueprint": blueprint.id, "bounds": area, "rotation": rotation, "island": context.island_at(origin)})
			break

func _valid_site(context: TerrainGenerationContext, area: Rect2i) -> bool:
	for site in context.ruins:
		if area.grow(context.profile.ruin_spacing / 2).intersects(site.bounds.grow(context.profile.ruin_spacing / 2)):
			return false
	for y in range(area.position.y - 3, area.end.y + 3):
		for x in range(area.position.x - 3, area.end.x + 3):
			var pos = Vector2i(x, y)
			if context.reserved(pos, 8) or not context.is_land(x, y):
				return false
	return true

func _stamp(world: WorldData, blueprint: Dictionary, area: Rect2i, rotation: int, rng: RandomNumberGenerator) -> Array[Dictionary]:
	var exits: Array[Dictionary] = []
	var rows: Array = blueprint.rows
	var width: int = rows[0].length()
	var height = rows.size()
	var range_values: Array = blueprint.get("wall_decay", [0.22, 0.42])
	var decay = rng.randf_range(range_values[0], range_values[1])
	var floor_loss: float = blueprint.get("floor_loss", decay * 0.8)
	var damage = _damage(rows, decay, floor_loss, rng)
	var path_tile = WorldTypes.Tile.DIRT_ROAD if rng.randf() < 0.7 else WorldTypes.Tile.STONE_ROAD
	for y in range(height):
		for x in range(width):
			var offset = _rotate(Vector2i(x, y), Vector2i(width, height), rotation)
			var pos = area.position + offset
			var mark: String = rows[y][x]
			var local = Vector2i(x, y)
			match mark:
				"#":
					if not damage.walls.has(local):
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.WALL, WorldTypes.Tile.BLACK_WALL)
				".", "+":
					if mark == "+" or not damage.floors.has(local):
						# Mostly intact floors keep rooms readable; damage is occasional wear.
						var wear = rng.randf()
						var tile = WorldTypes.Tile.CLEAN_FLOOR
						if wear >= 0.9:
							tile = WorldTypes.Tile.CRACKED_FLOOR if wear < 0.98 else WorldTypes.Tile.CRACKED_FLOOR2
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.FLOOR, tile)
				"=":
					if not damage.fences.has(local):
						world.set_cell(pos.x, pos.y, WorldTypes.Layer.FENCE, WorldTypes.Tile.WOODDEN_FENCE)
				":":
					# Keep the centerline connected; wear comes from the road artwork.
					world.set_cell(pos.x, pos.y, WorldTypes.Layer.PATH, path_tile)
					var direction = _outward(Vector2i(x, y), Vector2i(width, height))
					if direction != Vector2i.ZERO:
						var next = _rotate(Vector2i(x, y) + direction, Vector2i(width, height), rotation)
						exits.append({"position": pos, "direction": next - offset, "tile": path_tile})
	return exits

func _damage(rows: Array, decay: float, floor_loss: float, rng: RandomNumberGenerator) -> Dictionary:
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

func _rotate(pos: Vector2i, dimensions: Vector2i, turns: int) -> Vector2i:
	match turns:
		1: return Vector2i(dimensions.y - 1 - pos.y, pos.x)
		2: return Vector2i(dimensions.x - 1 - pos.x, dimensions.y - 1 - pos.y)
		3: return Vector2i(pos.y, dimensions.x - 1 - pos.x)
	return pos
