class_name WeatherShelter
extends RefCounted

# The roof's real boxes own the hard rain mask in G. The unused native B/A
# channels carry rounded snow shelter and its edge direction. The coarse
# relief strip remains untouched; no new GPU texture or per-frame query.
static func footprints(snapshot: WorldData, coords: Vector2i, visuals: TileVisuals) -> Array[Dictionary]:
	var boxes: Array[Dictionary] = []
	var origin = coords * WorldTypes.CHUNK_SIZE
	var side = IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS
	var margin = IslandGround.MARGIN * WorldTypes.CELL_PIXELS
	var area = Rect2i(origin - Vector2i.ONE * IslandGround.MARGIN,Vector2i.ONE * IslandGround.FIELD_SIZE)
	for owner: Vector2i in snapshot.chunks:
		var chunk: WorldChunkData = snapshot.chunks[owner]
		for entry: Vector3i in chunk.objects:
			if entry.z != WorldTypes.Layer.ROOF: continue
			var cell = owner * WorldTypes.CHUNK_SIZE + Vector2i(entry.x,entry.y)
			if not area.has_point(cell): continue
			var profile = visuals.shadow_profile(chunk.objects[entry])
			var shelter = _snow_shelter(snapshot, cell)
			for box: AABB in profile.boxes(0):
				var start = Vector2((cell - origin) * WorldTypes.CELL_PIXELS + Vector2i.ONE * margin)
				start += Vector2(box.position.x,box.position.z / FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.PIXELS_PER_UNIT
				var end = start + Vector2(box.size.x,box.size.z / FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.PIXELS_PER_UNIT
				var first = Vector2i((start - Vector2.ONE * 0.5).ceil()).clamp(Vector2i.ZERO,Vector2i.ONE * side)
				var last = Vector2i((end - Vector2.ONE * 0.5).ceil()).clamp(Vector2i.ZERO,Vector2i.ONE * side)
				var rect = Rect2i(first,last-first)
				if rect.has_area(): boxes.append({"rect": rect, "snow": shelter})
	return boxes

const COMPASS = [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN,
	Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1)]

# A recess behind a standing wall stays dry. A projecting roof still
# intercepts rain, but loose snow blows in through the broken side.
static func _snow_shelter(world: WorldData, cell: Vector2i) -> int:
	if world.has_cell(cell.x, cell.y, WorldTypes.Layer.WALL): return 204
	var floor_tile = world.has_cell(cell.x, cell.y, WorldTypes.Layer.FLOOR)
	var attached = false
	var shelter = 255
	for step: Vector2i in (IslandGround.OFFSETS if floor_tile else COMPASS):
		for distance in range(1, 4):
			var p = cell + step * distance
			if world.has_cell(p.x, p.y, WorldTypes.Layer.WALL):
				attached = true
				break
			if not world.has_cell(p.x, p.y, WorldTypes.Layer.ROOF):
				shelter = mini(shelter, (distance - 1) * 40)
				break
			var supported = world.has_cell(p.x, p.y, WorldTypes.Layer.FLOOR)
			if floor_tile:
				if not supported: return 142
				break
			if supported: attached = true
	return shelter if attached and not floor_tile else 255

static func stamp(field: Dictionary, boxes: Array[Dictionary]) -> void:
	if boxes.is_empty(): return
	assert(field.size.x == IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS)
	field.values = TerrainKernel.roof_shelter(field.values, boxes)

# Screen precipitation spans multiple chunks. Keep a cell-sized copy of
# shelter and warm light only for occupied chunks. The native masks above
# remain the source of truth for ground snow, puddles and individual eaves.
static func falling_weather(field: Dictionary) -> void:
	var side = WorldTypes.CHUNK_SIZE
	var full = field.size.x == IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS
	if not full and not field.get("street_lights",false): return
	var stride: int = field.size.x
	var row: int = field.size.y - IslandGround.FIELD_SIZE
	var data: PackedByteArray = field.values
	var mask = PackedByteArray()
	mask.resize(side * side * 2)
	var nonempty = false
	for y in side:
		var offset = (y + IslandGround.MARGIN) * WorldTypes.CELL_PIXELS + WorldTypes.CELL_PIXELS / 2
		var sources = (row + y) * stride + IslandGround.FIELD_SIZE
		for x in side:
			var index = (y * side + x) * 2
			if full:
				var column = (x + IslandGround.MARGIN) * WorldTypes.CELL_PIXELS + WorldTypes.CELL_PIXELS / 2
				mask[index] = data[(offset * stride + column) * 4 + 1]
				if mask[index] != 0: nonempty = true
			var light = data[(sources + x) * 4 + 3]
			if not light: continue
			var k = (light - 1) % 49
			var delta = Vector2i(k % 7 - 3, k / 7 - 3)
			mask[index+1] = roundi(255.0 * maxf(0.0, 1.0 - delta.length() * 0.32))
			nonempty = true
	if nonempty: field.falling_weather = mask
