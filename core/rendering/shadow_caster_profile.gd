class_name ShadowCasterProfile
extends RefCounted

# Asset-local geometry compiled once, then shared by all instances and workers.
# X/Z are native map pixels; authored Y is native apparent height. No Resources
# or scene nodes are needed to compile or use these templates.
const SIDES = [2, 8, 32, 128] # N, W, E, S in the atlas neighbour mask.
const DIRECTIONS = [Vector2.UP, Vector2.LEFT, Vector2.RIGHT, Vector2.DOWN]
const CONTACT_OVERLAP = 0.06

var anchor: Vector2
var sprite_height: float = 0.0
var shrub_height: float = 0.0
var shrub_width: Vector2
var connected: bool = false
var _boxes: Array[Array] = []
var _bounds: Array[AABB] = []
var _instances: Array[PackedFloat32Array] = []
var _contacts: Array[Dictionary] = []

func _init(definition: Dictionary) -> void:
	anchor = Vector2(definition.anchor[0], definition.anchor[1])
	for part in definition.parts:
		match part.kind:
			"sprite": sprite_height = part.height * FoliageChunkBuilder.HEIGHT_SCALE
			"shrub":
				shrub_height = part.height * FoliageChunkBuilder.HEIGHT_SCALE
				shrub_width = Vector2(part.width[0], part.width[1])
			"connected_box": connected = true
	for mask in range(16 if connected else 1):
		var boxes: Array[AABB] = []
		for part in definition.parts:
			if part.kind == "box":
				boxes.append(_box(part, Vector2.RIGHT))
			elif part.kind == "connected_box":
				for side in range(4):
					if mask & (1 << side):
						boxes.append(_box(part, DIRECTIONS[side]))
		var bounds = AABB()
		var instances = PackedFloat32Array()
		for box in boxes:
			bounds = bounds.merge(box) if bounds.has_volume() else box
			FoliageChunkBuilder._append_instance(instances, box.get_center(), box.size, Vector4.ZERO)
		boxes.make_read_only()
		_boxes.append(boxes)
		_bounds.append(bounds)
		_instances.append(instances)
		_contacts.append(ContactOcclusion.compile(boxes))
	_boxes.make_read_only()
	_bounds.make_read_only()
	_instances.make_read_only()
	_contacts.make_read_only()

func boxes(neighbour_mask: int) -> Array:
	return _boxes[_variant(neighbour_mask)]

func bounds(neighbour_mask: int) -> AABB:
	return _bounds[_variant(neighbour_mask)]

func contact(neighbour_mask: int) -> Dictionary:
	return _contacts[_variant(neighbour_mask)]

func append_solids(buffer: PackedFloat32Array, translation: Vector3, neighbour_mask: int) -> void:
	# Copy baked transforms as one block. Only the three translation slots
	# change per instance; cached templates are never modified by workers.
	var start = buffer.size()
	buffer.append_array(_instances[_variant(neighbour_mask)])
	for index in range(start, buffer.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
		buffer[index + 3] += translation.x
		buffer[index + 7] += translation.y
		buffer[index + 11] += translation.z

func casts_shadow() -> bool:
	return connected or not _boxes[0].is_empty() or sprite_height > 0.0 or shrub_height > 0.0

func _variant(mask: int) -> int:
	if not connected:
		return 0
	return int(bool(mask & 2)) | (int(bool(mask & 8)) << 1) | (int(bool(mask & 32)) << 2) | (int(bool(mask & 128)) << 3)

func _box(part: Dictionary, direction: Vector2) -> AABB:
	var center = Vector3(part.center[0], part.center[1], part.center[2])
	var size = Vector3(part.size[0], part.size[1], part.size[2])
	var transverse = Vector2(-direction.y, direction.x)
	var ground = anchor + direction * center.x + transverse * center.z
	var extent = direction.abs() * size.x + transverse.abs() * size.z
	center = Vector3(ground.x, center.y * FoliageChunkBuilder.HEIGHT_SCALE - CONTACT_OVERLAP, ground.y * FoliageChunkBuilder.GROUND_SCALE)
	size = Vector3(extent.x, size.y * FoliageChunkBuilder.HEIGHT_SCALE, extent.y * FoliageChunkBuilder.GROUND_SCALE)
	return AABB(center - size * 0.5, size)
