class_name FarmLayouts
extends RefCounted

# Cell-space plans, independent of terrain selection, art and scene nodes.
# Orthogonal outlines keep the original fence sprites connected at each turn.
const NAMES = ["corner_croft", "l_shaped_field", "terraced_field", "split_parcels"]

static func compose(size: Vector2i, style: int) -> Dictionary:
	style %= NAMES.size()
	var w = size.x - 1
	var h = size.y - 1
	var cut_x = maxi(3, size.x / 3)
	var cut_y = maxi(3, size.y / 3)
	var vertices: Array[Vector2i]
	match style:
		0:
			vertices = [Vector2i(cut_x, 0), Vector2i(w, 0), Vector2i(w, h - 2), Vector2i(w - 3, h - 2), Vector2i(w - 3, h), Vector2i(0, h), Vector2i(0, 2), Vector2i(cut_x, 2)]
		1:
			vertices = [Vector2i.ZERO, Vector2i(w - cut_x, 0), Vector2i(w - cut_x, cut_y), Vector2i(w, cut_y), Vector2i(w, h), Vector2i(0, h)]
		2:
			vertices = [Vector2i.ZERO, Vector2i(w - 4, 0), Vector2i(w - 4, cut_y), Vector2i(w, cut_y), Vector2i(w, h), Vector2i(3, h), Vector2i(3, h - cut_y), Vector2i(0, h - cut_y)]
		_:
			vertices = [Vector2i.ZERO, Vector2i(w, 0), Vector2i(w, h), Vector2i(3, h), Vector2i(3, h - 3), Vector2i(0, h - 3)]
	var outline: Array[Vector2i] = []
	var boundary: Dictionary[Vector2i, bool] = {}
	for index in range(vertices.size()):
		for pos in TrailCurve.line(vertices[index], vertices[(index + 1) % vertices.size()]):
			if not boundary.has(pos):
				boundary[pos] = true
				outline.append(pos)
	var mask: Dictionary[Vector2i, bool] = {}
	var footprint: Array[Vector2i] = []
	for y in range(size.y):
		for x in range(size.x):
			var pos = Vector2i(x, y)
			if boundary.has(pos) or _inside(pos, vertices):
				mask[pos] = true
				footprint.append(pos)
	return {"shape": NAMES[style], "size": size, "mask": mask, "outline": outline, "footprint": footprint}

static func gate(layout: Dictionary, source: Vector2i) -> Dictionary:
	var best = {}
	var distance = INF
	for index in range(layout.outline.size()):
		var pos: Vector2i = layout.outline[index]
		var before: Vector2i = layout.outline[(index + layout.outline.size() - 1) % layout.outline.size()]
		var after: Vector2i = layout.outline[(index + 1) % layout.outline.size()]
		if before + after != pos * 2: # Avoid one-cell corner openings.
			continue
		for step in TerrainGenerationContext.NEIGHBORS:
			if layout.mask.has(pos + step) or layout.mask.has(pos + step * 2) or layout.mask.has(pos + step * 3):
				continue
			var delta = Vector2(source - pos)
			var cost = delta.length_squared() + maxf(0.0, -delta.dot(Vector2(step))) * 8.0
			if cost < distance:
				distance = cost
				best = {"position": pos, "direction": step}
	return best

static func cultivation(layout: Dictionary, entrance: Dictionary) -> Dictionary:
	var fences: Dictionary[Vector2i, bool] = {}
	for pos in layout.outline:
		fences[pos] = true
	fences.erase(entrance.position)
	var gates: Array[Vector2i] = [entrance.position]
	# Two parcels share a deliberate internal opening. The outer entrance must
	# never open directly into this dividing fence.
	if layout.shape == "split_parcels" and layout.size.x >= 18:
		var x: int = layout.size.x / 2
		if entrance.direction.y != 0 and absi(x - entrance.position.x) < 2:
			x += -3 if entrance.position.x >= x else 3
		var y: int = clampi(entrance.position.y if entrance.direction.x != 0 else layout.size.y / 2, 3, layout.size.y - 4)
		var opening = Vector2i(x, y)
		gates.append(opening)
		for row in range(layout.size.y):
			var pos = Vector2i(x, row)
			if pos != opening and layout.mask.has(pos):
				fences[pos] = true
	var beds: Array[Rect2i] = []
	for y in range(3, layout.size.y - 2, 3):
		var start = -1
		for x in range(layout.size.x + 1):
			var pos = Vector2i(x, y)
			var available = x < layout.size.x and layout.mask.has(pos)
			if entrance.direction.x != 0 and y == entrance.position.y or entrance.direction.y != 0 and x == entrance.position.x:
				available = false
			if available:
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						if fences.has(pos + Vector2i(dx, dy)) or not layout.mask.has(pos + Vector2i(dx, dy)):
							available = false
			if available and start < 0:
				start = x
			elif not available and start >= 0:
				if x - start >= 3:
					beds.append(Rect2i(start, y, x - start, 1))
				start = -1
	return {"fences": fences.keys(), "gates": gates, "beds": beds}

static func _inside(pos: Vector2i, vertices: Array[Vector2i]) -> bool:
	var inside = false
	for index in range(vertices.size()):
		var a = vertices[index]
		var b = vertices[(index + 1) % vertices.size()]
		if (a.y > pos.y) != (b.y > pos.y) and pos.x < a.x + float(pos.y - a.y) * (b.x - a.x) / (b.y - a.y):
			inside = not inside
	return inside
