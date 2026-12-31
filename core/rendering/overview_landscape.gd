class_name OverviewLandscape
extends RefCounted

# Render the authoritative material and planting fields.
# One field sample covers 4x4 cells; chunk grids retain cross-border crowns.
const STRIDE = 4
const GRID = WorldTypes.CHUNK_SIZE / STRIDE
const OBJECTS = GRID * GRID
const CHANNELS = 2
const TREE_SCALE = LightloomTreeGeometry.DISPLAY_SCALE
# The pilot chart only needs the first survey plane. Soundings and
# buildings already come from their own fields. Count sand over a plot
# instead of printing isolated habitat pixels at high magnification.
static func chart_fields(chunks: Dictionary, districts := false) -> Dictionary:
	var plots := {}
	var roots: Array[Vector2i] = []
	for coords: Vector2i in chunks:
		var chunk: Dictionary = chunks[coords]
		var plane := PackedColorArray()
		plane.resize(OBJECTS * (CHANNELS if districts else 1))
		plane.fill(Color(0,0,0,0))
		var terrain: PackedInt32Array = chunk.terrain
		var index := terrain.find(WorldTypes.Tile.SAND)
		while index >= 0:
			var bin := (index / (WorldTypes.CHUNK_SIZE*STRIDE))*GRID + (index % WorldTypes.CHUNK_SIZE)/STRIDE
			plane[bin].b += 1.0 / (STRIDE*STRIDE)
			index = terrain.find(WorldTypes.Tile.SAND,index+1)
		for local: Vector3i in chunk.objects:
			if chunk.objects[local] == WorldTypes.Tile.TREE:
				roots.append(coords*WorldTypes.CHUNK_SIZE + Vector2i(local.x,local.y))
			elif districts:
				var i := OBJECTS + (local.y / STRIDE) * GRID + local.x / STRIDE
				match local.z:
					WorldTypes.Layer.WALL: plane[i].r += 1.0 / (STRIDE*STRIDE)
					WorldTypes.Layer.FLOOR: plane[i].g += 1.0 / (STRIDE*STRIDE)
					WorldTypes.Layer.PATH: plane[i].b += 1.0 / (STRIDE*STRIDE)
		plots[coords] = plane
	return RenderKernel.overview_canopy(plots,roots,TREE_SCALE)

static func levels(chunks: Dictionary, stride: int) -> Array:
	if chunks.is_empty(): return []
	var result := [chart_fields(chunks,stride > 2)]
	var scale := STRIDE
	while scale < stride:
		scale *= 2
		var parent: Dictionary = {}
		for coords in result[-1]:
			var target = Vector2i(WorldTypes.floor_div(coords.x, 2), WorldTypes.floor_div(coords.y, 2))
			if not parent.has(target):
				var empty = PackedColorArray()
				empty.resize(OBJECTS * CHANNELS)
				empty.fill(Color(0, 0, 0, 0))
				parent[target] = empty
			var samples: PackedColorArray = parent[target]
			var source: PackedColorArray = result[-1][coords]
			var offset = Vector2i(posmod(coords.x, 2), posmod(coords.y, 2)) * (GRID / 2)
			for y in range(GRID):
				for x in range(GRID):
					var next = (offset.y + y / 2) * GRID + offset.x + x / 2
					for channel in range(CHANNELS):
						samples[next + OBJECTS * channel] += source[y * GRID + x + OBJECTS * channel] * 0.25
			parent[target] = samples
		result.append(parent)
	return result
