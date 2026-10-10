class_name ShoreProfile
extends RefCounted

enum Edge { STEEP, GENTLE }
const REACH = 1.5 # Only corner cells of a tile containing water need a profile.
const SURVEY = 6

# A fixed survey of the shared elevation field, averaged along the coast.
# No chunk seed, mutable history, or material-specific shoreline generator.
static func classify(land: PackedByteArray, height: PackedFloat32Array, known: PackedByteArray,
		width: int, index: int, outward: Vector2, distance: float) -> int:
	return edge(survey(land, height, known, width, index, outward, distance))

static func edge(sample: Vector3) -> int:
	return Edge.GENTLE if sample.x < 3.0 and sample.y < 4.0 and sample.z < 1.1 else Edge.STEEP

static func beach_suitability(sample: Vector3) -> float:
	# The same geometry rule as rendered banks, with tapered beach endings.
	return (1.0 - smoothstep(1.8, 3.0, sample.x)) * (1.0 - smoothstep(2.0, 4.0, sample.y)) * (1.0 - smoothstep(0.6, 1.1, sample.z))

static func outward(land: PackedByteArray, width: int, index: int) -> Vector2:
	var point = Vector2i(index % width, index / width)
	var direction = Vector2.ZERO
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var next = point + Vector2i(dx, dy)
			if next.x >= 0 and next.x < width and next.y >= 0 and next.y < land.size() / width and land[next.y * width + next.x] == 0:
				direction += Vector2(dx, dy)
	return direction.normalized()

# A compact value: waterline drop, nearshore depth, offshore grade. Generation
# has a complete field (empty known mask); streamed workers reject unknown data.
static func survey(land: PackedByteArray, height: PackedFloat32Array, known: PackedByteArray,
		width: int, index: int, outward: Vector2, distance: float) -> Vector3:
	var missing = Vector3(INF, INF, INF)
	if (not known.is_empty() and known[index] == 0) or distance > REACH or outward.length_squared() < 0.5:
		return missing
	var point = Vector2(index % width, index / width)
	var anchor = point + outward * maxf(0.0, distance - 0.5)
	var tangent = Vector2(-outward.y, outward.x)
	var near_depth = 0.0
	var grade = 0.0
	var bank_drop = 0.0
	var count = 0
	for shift in [-3.0, 0.0, 3.0]:
		var coast = anchor + tangent * shift
		# Survey cell centres on both sides of the waterline. Whole offsets
		# from its half-cell anchor otherwise round opposite coast directions
		# into different rows, sometimes sampling higher ground inland.
		var near = Vector2i((coast + outward * 1.5).round())
		var far = Vector2i((coast + outward * (SURVEY - 0.5)).round())
		var inland = Vector2i((coast - outward * 0.5).round())
		var waterline = Vector2i((coast + outward * 0.5).round())
		if not _inside(near, width, land.size()) or not _inside(far, width, land.size()) or not _inside(inland, width, land.size()) or not _inside(waterline, width, land.size()):
			continue
		var a = near.y * width + near.x
		var b = far.y * width + far.x
		var c = inland.y * width + inland.x
		var d = waterline.y * width + waterline.x
		if not known.is_empty() and (known[a] == 0 or known[b] == 0 or known[c] == 0 or known[d] == 0):
			continue
		if land[a] != 0 or land[b] != 0 or land[c] == 0 or land[d] != 0:
			continue
		var depth = maxf(0.0, -height[a])
		near_depth += depth
		grade += maxf(0.0, (-height[b] - depth) / (SURVEY - 2.0))
		bank_drop += maxf(0.0, height[c] - height[d])
		count += 1
	if count == 0:
		return missing
	# The drop at the waterline describes the bank, not the hill behind it.
	# A shallow shelf still cannot flatten an abrupt grassy or muddy cliff.
	return Vector3(bank_drop, near_depth, grade) / count

static func _inside(point: Vector2i, width: int, count: int) -> bool:
	return point.x >= 0 and point.x < width and point.y >= 0 and point.y < count / width
