class_name ShoreProfile
extends RefCounted

enum Edge { STEEP, GENTLE }
const REACH = 4.0
const SURVEY = 6

# A fixed survey of the shared elevation field, averaged along the coast.
# No chunk seed, mutable history, or material-specific shoreline generator.
static func classify(land: PackedByteArray, height: PackedFloat32Array, known: PackedByteArray,
		width: int, index: int, outward: Vector2, distance: float, tile: int) -> int:
	if tile == WorldTypes.Tile.SAND:
		return Edge.GENTLE
	var fallback = Edge.STEEP
	if known[index] == 0 or distance > REACH or outward.length_squared() < 0.5:
		return fallback
	var point = Vector2(index % width, index / width)
	var anchor = point + outward * maxf(0.0, distance - 0.5)
	var tangent = Vector2(-outward.y, outward.x)
	var near_depth = 0.0
	var grade = 0.0
	var rise = 0.0
	var count = 0
	for shift in [-3.0, 0.0, 3.0]:
		var coast = anchor + tangent * shift
		var near = Vector2i((coast + outward * 2.0).round())
		var far = Vector2i((coast + outward * SURVEY).round())
		var inland = Vector2i((coast - outward * 1.0).round())
		var a = near.y * width + near.x
		var b = far.y * width + far.x
		var c = inland.y * width + inland.x
		if known[a] == 0 or known[b] == 0 or known[c] == 0 or land[a] != 0 or land[b] != 0 or land[c] == 0:
			continue
		var depth = maxf(0.0, -height[a])
		near_depth += depth
		grade += maxf(0.0, (-height[b] - depth) / (SURVEY - 2.0))
		rise += maxf(0.0, height[c])
		count += 1
	if count == 0:
		return fallback
	# A shallow seabed cannot flatten a raised grassy or muddy cliff.
	var low_land = rise / count < 2.4
	return Edge.GENTLE if low_land and near_depth / count < 4.0 and grade / count < 1.1 else Edge.STEEP
