class_name MeshObjectBuilder
extends RefCounted

const DEPTH_TIERS = 16
const DETAIL_SCATTER_PIXELS = 6
# One worker owns this layout for the lifetime of one chunk build. Neighbour
# shadows, visible meshes and contact all sample the same drawing and pose.
class Layout:
	var _visuals: TileVisuals
	var _world: WorldData
	var _origin: Vector2i
	var _seed: int
	var roots: Dictionary[Vector3i, Dictionary] = {}

	func _init(visuals: TileVisuals, world: WorldData, coords: Vector2i, seed_value: int):
		_visuals = visuals
		_world = world
		_origin = coords * WorldTypes.CHUNK_SIZE
		_seed = seed_value

	func plant(cell: Vector2i, layer: int, tile: int, name: String = "", detail_info: Dictionary = {}) -> Dictionary:
		if tile < 0 and name.is_empty(): return {}
		var key = Vector3i(cell.x, cell.y, layer)
		if roots.has(key): return roots[key]
		if name.is_empty(): name = _visuals.mesh_preset(tile, _world, cell)
		if name.is_empty(): return {}
		var preset: Dictionary = _visuals.mesh_objects.presets[name]
		var variant = MeshObjectBuilder.variant_for(preset, cell, _seed)
		# Subtract addresses before converting to float even at remote islands.
		var pose = MeshObjectBuilder.transform_for(preset, variant, cell - _origin, cell, _seed, detail_info)
		var result = {"variant": variant, "transform": pose}
		roots[key] = result
		return result

	func detail(item: Dictionary) -> Dictionary:
		return plant(item.cell, WoodlandDetails.LAYER, -1, item.preset, item)

# One root cell owns every part, including overhanging crowns. The viewport
# keeps the owner's halo visible and batches by shared mesh/material.
static func build(cells: Array[PackedInt32Array], coords: Vector2i, visuals: TileVisuals, seed_value: int, neighbour_spans: Dictionary = {}, details: Array[Dictionary] = [], world: WorldData = null, layout: Layout = null) -> Array[PackedFloat32Array]:
	if layout == null: layout = Layout.new(visuals, world, coords, seed_value)
	var buffers: Array[PackedFloat32Array] = []
	buffers.resize(visuals.mesh_objects.batches.size())
	var origin = coords * WorldTypes.CHUNK_SIZE
	for layer in visuals.mesh_layers:
		if cells[layer].count(-1) == cells[layer].size():
			continue
		for y in range(WorldTypes.CHUNK_SIZE):
			for x in range(WorldTypes.CHUNK_SIZE):
				var tile = cells[layer][(y + 1) * FoliageChunkBuilder.STRIDE + x + 1]
				var cell = origin + Vector2i(x, y)
				if tile < 0: continue
				var root = layout.plant(cell, layer, tile)
				if root.is_empty(): continue
				var variant: Dictionary = root.variant
				var transform: Transform3D = root.transform
				var depth = float(depth_order(cell, seed_value)) / float(DEPTH_TIERS-1)
				var local_root = Vector3i(x, y, layer)
				var span: Vector2i = neighbour_spans.get(local_root, Vector2i.ZERO)
				for part in variant.parts:
					_append(buffers[part], transform, Vector4(depth, 0.0, span.x, span.y))
	for detail: Dictionary in details:
		var cell: Vector2i = detail.cell
		if WorldData.chunk_at(cell) != coords: continue
		var local = cell - origin
		var root = layout.detail(detail)
		var variant: Dictionary = root.variant
		var transform: Transform3D = root.transform
		var span: Vector2i = neighbour_spans.get(Vector3i(local.x, local.y, WoodlandDetails.LAYER), Vector2i.ZERO)
		var data = Vector4(float(depth_order(cell, seed_value)) / float(DEPTH_TIERS-1), float(detail.get("water_depth", 0.0)) / 32.0, span.x, span.y)
		for part in variant.parts:
			_append(buffers[part], transform, data)
	return buffers

static func depth_order(cell: Vector2i, seed_value: int) -> int:
	# Sixteen distinct tiers cover mature crowns up to 128 native pixels. A seeded row
	# permutation keeps every potentially touching same-row root distinct,
	# instead of relying on tiny random offsets below depth-buffer precision.
	var row = FoliageChunkBuilder._hash(0, cell.y, seed_value + 5639) & 7
	var original = ((posmod(cell.x,8)*5)^row)&7
	# Preserve the original Grove ordering; only split previously tied roots
	# eight cells apart, which can now touch under a mature tropical crown.
	return original*2+posmod(WorldTypes.floor_div(cell.x,8),2)

# Each aligned 4×4 square samples all sixteen slots in the distribution.
# The four squares in an 8×8 block use different quarters of each slot.
# Separate similar ranks in both directions to break up repeated crowns.
const CANOPY_RANK = [
	20, 28, 12, 60, 25, 45, 21, 53,
	52, 44, 56, 48, 17, 33, 57, 41,
	 8,  0, 36, 40,  9,  5, 13, 49,
	16,  4, 32, 24, 61, 37, 29,  1,
	38, 58, 46, 54, 15, 43, 19,  7,
	42, 26, 10,  2, 31, 51, 23, 47,
	14, 62, 50, 18, 59, 39,  3, 11,
	22, 30, 34,  6, 63, 35, 27, 55,
]

# Share the orientation over the whole stand. A shape depends only on
# the root, so loading or cutting a neighbour cannot change this drawing.
static func _stand_sample(root: Vector2i, seed_value: int, jitter: float, spaced: bool, spacing: int, cycle: int) -> float:
	var cell = root
	if spacing > 2:
		var half = (spacing - 1) >> 1
		cell = Vector2i(WorldTypes.floor_div(cell.x + half, spacing),
			WorldTypes.floor_div(cell.y + half, spacing))
	var dense = spaced and spacing == 1
	var shift = 5 if dense else 4
	var stand = WorldTypes.coordinate_hash(cell.x >> shift, cell.y >> shift, seed_value)
	var lane = cell.x if stand & 4 else cell.y
	var row = cell.y if stand & 4 else cell.x
	if stand & 8: row = ~row if dense or spacing == 2 else -row
	if spacing == 2:
		# Palms use two ranks per drawing. Both strides cover all 12
		# in a 4×4 planting at two-cell spacing and keep a gap of at
		# least two ranks for roots up to three cells apart.
		var stride = 2 if stand & 16 else 11
		var phase = posmod(stride * lane + 9 * row + (stand >> 8), 24)
		return (phase + jitter) / 24.0
	if dense:
		if stand & 16: lane = ~lane
		if cycle > 0:
			# In short, evenly weighted lists give each adjacent root a
			# different slot, including the diagonals of a four-palm set.
			var slot: int = (lane & 1) + 2 * (row & 1) if cycle == 4 else lane + 3 * row
			return (posmod(slot + (stand >> 8), cycle) + jitter) / float(cycle)
		var rank: int = CANOPY_RANK[((row & 7) << 3) | (lane & 7)]
		# Adjacent blocks advance through the same sixteen slots in
		# different orders. Each block keeps its full set of 64 ranks.
		var phase = 16 * (lane >> 3) + 28 * (row >> 3)
		return (((rank + phase + (stand >> 8)) & 63) + jitter) / 64.0
	# Each lane spans four ranks. Resolve small stands down to the
	# actual trunk cell, so two saplings near the ends of a lane can
	# differ. Wider stands use quarters where they fit whole cells.
	var across = 4 * lane
	if spacing == 3 or spacing % 4 == 0:
		var axis = root.x if stand & 4 else root.y
		across = WorldTypes.floor_div(4 * axis + ((spacing - 1) >> 1), spacing)
	var rank = (across + 7 * row - (lane >> 2) + (stand >> 8)) & 15
	return (rank + jitter) / 16.0

static func variant_for(preset: Dictionary, cell: Vector2i, seed_value: int) -> Dictionary:
	cell.x = WorldGeography.wrap_x(cell.x)
	var sample_value = FoliageChunkBuilder._hash(cell.x, cell.y, seed_value + 5107) / 2147483648.0
	if preset.variants.size() > 1:
		# Match the spacing of this family. Keep the fine-grained jitter
		# above tied to each actual root.
		var spacing: int = preset.get("variant_spacing", 1)
		var spaced = preset.has("variant_spacing")
		if spaced or preset.variants.size() >= 5:
			sample_value = _stand_sample(cell, seed_value + 37391, sample_value, spaced, spacing, preset.get("variant_cycle", 0))
		else:
			sample_value = WorldTypes.patch_sample(cell, seed_value + 37391, sample_value, preset.variants.size() == 2)
	for index in range(preset.distribution.size()):
		if sample_value < preset.distribution[index]:
			return preset.variants[index]
	assert(false, "Every spawn sample belongs to the compiled variant distribution")
	return {}

static func transform_for(preset: Dictionary, variant: Dictionary, local_cell: Vector2i, cell: Vector2i, seed_value: int, detail_info: Dictionary = {}) -> Transform3D:
	var key = FoliageChunkBuilder._hash(WorldGeography.wrap_x(cell.x), cell.y, seed_value + 5107)
	var variation = float((key >> 3) & 65535) / 65535.0
	var scale_value = lerpf(variant.scale.x, variant.scale.y, variation)
	var basis = Basis(Vector3.UP, float((key >> 8) & 255) / 255.0 * preset.yaw_range).scaled(preset.presentation_scale * scale_value)
	var point = Vector2(local_cell) * WorldTypes.CELL_SIZE + preset.anchor
	if String(variant.get("family", "")).begins_with("detail:"):
		# The logical cell owns the prop. Its planted foot can occupy any of
		# several native texels, so a patch of lichen does not trace tile centres.
		var scatter = FoliageChunkBuilder._hash(WorldGeography.wrap_x(cell.x), cell.y, seed_value + 38719)
		var offset = Vector2(scatter % (2 * DETAIL_SCATTER_PIXELS + 1) - DETAIL_SCATTER_PIXELS,
			-((scatter >> 9) % (DETAIL_SCATTER_PIXELS + 1)))
		# Plants side by side share the drift of the patch. At most two
		# pixels of independent scatter leave twelve between their stems.
		if detail_info.has("drift_x"):
			offset.x = detail_info.drift_x + scatter % 5 - 2
		var border: Vector2i = detail_info.get("border", Vector2i.ZERO)
		# A cultivated strip leaves the wall face clear. Scatter along
		# its length, with the root on the open side of the planting cell.
		if border.x: offset.x = -border.x * (5 + (scatter & 1))
		elif border.y < 0: offset.y = 0.0
		point += offset / WorldTypes.PIXELS_PER_UNIT
	return Transform3D(basis, Vector3(point.x, 0.0, point.y * FoliageChunkBuilder.GROUND_SCALE))

static func _append(buffer: PackedFloat32Array, transform: Transform3D, custom: Vector4) -> void:
	var basis = transform.basis
	buffer.append_array(PackedFloat32Array([
		basis.x.x, basis.y.x, basis.z.x, transform.origin.x,
		basis.x.y, basis.y.y, basis.z.y, transform.origin.y,
		basis.x.z, basis.y.z, basis.z.z, transform.origin.z,
		custom.x, custom.y, custom.z, custom.w]))
