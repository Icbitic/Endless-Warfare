extends RefCounted

# Built once from a native painting at export. Each branch carries a small
# group of leaves at a different depth. The whole tree is one indexed mesh.
const STEPS = [Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN, Vector2i.RIGHT]
const GOLDEN_ANGLE = 2.39996323

var _pieces: Array[Dictionary] = [{}] # wood, then one group per crown highlight
var _tips: Array[Vector2i] = [Vector2i.ZERO]
var _vertices = PackedVector3Array()
var _faces = PackedInt32Array()
var _spacing: float

# Only the painted feet touch the ground. A fork in a mangrove has more
# than one contact, while a high, overhanging limb has none.
static func feet(art: Image, root_x: float, units: float = 1.0) -> Array[AABB]:
	var contacts: Array[AABB] = []
	var y = art.get_used_rect().end.y - 1
	var start = -1
	for x in art.get_width() + 1:
		if x < art.get_width() and art.get_pixel(x, y).a >= 0.5:
			if start < 0: start = x
		elif start >= 0:
			var r = minf(2.0, 0.5 * (x - start))
			contacts.append(AABB(Vector3(start - root_x, 0, -r) * units,
				Vector3(x - start, 2.0, 2.0 * r) * units))
			start = -1
	return contacts

static func build(art: Image, root_x: float, height: float, units: float = 1.0, tags: Array = []) -> ArrayMesh:
	var tree = new()
	var rect = art.get_used_rect()
	tree._spacing = clampf(rect.size.x * 0.155, 4.9, 7.0)
	tree._branches(art, rect, tags)
	for group in tree._pieces.size():
		tree._shell(group, rect, root_x, height, units)
	return NativePixelGeometry.volume_mesh(tree._vertices, PackedVector3Array(), tree._faces)

# A shadow can cover a pinhole inside a leaf cluster without changing
# sprite alpha. Flood through exposed wood as well as air so the gaps
# at forks and between roots keep their painted shapes.
static func canopy_mask(tags: Array, width: int) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(tags.size())
	mask.fill(1)
	var outside: Array[int] = []
	var bottom := tags.size() - width
	for i in tags.size():
		if tags[i] == 1: continue
		if i < width or i >= bottom or i % width == 0 or i % width == width - 1:
			mask[i] = 0
			outside.append(i)
	var head := 0
	while head < outside.size():
		var i := outside[head]
		head += 1
		for j: int in [i - width, i + width, i - 1, i + 1]:
			if j < 0 or j >= tags.size() or not mask[j] or tags[j] == 1: continue
			if absi(j % width - i % width) > 1: continue
			mask[j] = 0
			outside.append(j)
	return mask

# Small trees and shrubs without an authored material mask use warm bark,
# its dark outline and the bottom two planted rows as the trunk.
static func _infer_tags(art: Image, rect: Rect2i) -> Array:
	var tags := []
	tags.resize(art.get_width() * art.get_height())
	tags.fill(0)
	var wood: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var ink := art.get_pixel(x, y)
			if ink.a < 0.5: continue
			var bark := y >= rect.end.y - 2 or (ink.r - ink.g > 0.065 and ink.r - ink.b > 0.05)
			tags[y * art.get_width() + x] = 2 if bark else 1
			if bark: wood.append(Vector2i(x, y))
	for p in wood:
		for step in STEPS:
			var q: Vector2i = p + step
			if not rect.has_point(q): continue
			var i := q.y * art.get_width() + q.x
			if tags[i] == 1 and art.get_pixelv(q).get_luminance() < 0.23:
				tags[i] = 2
	return tags

func _branches(art: Image, rect: Rect2i, tags: Array) -> void:
	if tags.is_empty(): tags = _infer_tags(art, rect)
	var leaves = {}
	var canopy := canopy_mask(tags, art.get_width())
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var i := y * art.get_width() + x
			if canopy[i]:
				leaves[Vector2i(x, y)] = art.get_pixel(x, y).get_luminance()
			elif tags[i] == 2:
				_pieces[0][Vector2i(x, y)] = true

	# Start a group inside each sunlit mass, away from the outer edge.
	var ordered = leaves.keys()
	for p: Vector2i in ordered:
		for step in STEPS:
			if not leaves.has(p + step): leaves[p] -= 0.28
	ordered.sort_custom(func(a, b): return leaves[a] > leaves[b])
	var labels = {}
	var queue: Array[Vector2i] = []
	for p: Vector2i in ordered:
		var separate = true
		for i in range(1, _tips.size()):
			if _tips[i].distance_to(p) < _spacing:
				separate = false
				break
		if separate:
			labels[p] = _tips.size()
			_tips.append(p)
			queue.append(p)
	# Expand through opaque neighbours only. A narrow gap remains a gap.
	var head = 0
	for seed in ordered:
		if not labels.has(seed):
			labels[seed] = _tips.size()
			_tips.append(seed)
			queue.append(seed)
		while head < queue.size():
			var p = queue[head]
			head += 1
			var group: int = labels[p]
			while _pieces.size() <= group: _pieces.append({})
			_pieces[group][p] = true
			for step in STEPS:
				var q = p + step
				if leaves.has(q) and not labels.has(q):
					labels[q] = group
					queue.append(q)

func _shell(group: int, rect: Rect2i, root_x: float, height: float, units: float) -> void:
	var pixels = _pieces[group]
	var grid = {}
	for p: Vector2i in pixels:
		for corner in [p, p + Vector2i.RIGHT, p + Vector2i.DOWN, p + Vector2i.ONE]:
			grid[corner] = grid.get(corner, 0) + 1
	var sites = PackedVector2Array()
	var start = _vertices.size()
	var angle = cos(group * GOLDEN_ANGLE)
	var layer := sin(group * GOLDEN_ANGLE) * minf(7.5, sqrt(pixels.size()) * 0.72)
	for p: Vector2i in grid:
		var inside = grid[p] == 4
		if inside and (p.x % 2 or p.y % 2): continue
		sites.append(p)
		var rise = (height + 0.5) * float(rect.end.y - p.y) / rect.size.y - 0.5
		var radius = 0.7
		var depth = 0.0
		if group:
			var local = p - _tips[group]
			depth = layer + local.x * angle * 0.39 + local.y * 0.21
			if inside: radius += 1.0 + maxf(0.0, 1.0 - local.length() / _spacing) * 2.25
			# Every patch includes the sprite plane. Adjacent pixels share a
			# continuous core even when their tips reach opposite depths.
			radius += absf(depth) * 0.5
			depth *= 0.5
		elif inside:
			radius = 1.95
		_vertices.append(Vector3(p.x - root_x, rise, depth + radius) * units)
		_vertices.append(Vector3(p.x - root_x, rise, depth - radius) * units)
	_close(sites, start, pixels)

# Each unit contour edge must be in the Delaunay triangulation: the circle
# with this diameter contains no other lattice point. Reject outside faces,
# then join the front to the back at the remaining unpaired edges.
func _close(sites: PackedVector2Array, start: int, pixels: Dictionary) -> void:
	var triangles = Geometry2D.triangulate_delaunay(sites)
	var border = {}
	for j in range(0, triangles.size(), 3):
		var a = triangles[j]
		var b = triangles[j + 1]
		var c = triangles[j + 2]
		if not pixels.has(Vector2i((sites[a] + sites[b] + sites[c]) / 3.0)): continue
		if (sites[b] - sites[a]).cross(sites[c] - sites[a]) < 0.0:
			var swap = b
			b = c
			c = swap
		a = start + a * 2
		b = start + b * 2
		c = start + c * 2
		_faces.append_array(PackedInt32Array([a, c, b, a + 1, b + 1, c + 1]))
		for edge in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
			if not border.erase(Vector2i(edge.y, edge.x)): border[edge] = true
	for edge: Vector2i in border:
		var a = edge.x
		var b = edge.y
		_faces.append_array(PackedInt32Array([a, b, b + 1, a, b + 1, a + 1]))
