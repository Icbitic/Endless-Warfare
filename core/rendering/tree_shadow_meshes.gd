extends RefCounted

const CROWN_SHADER = preload("res://core/rendering/tree_canopy_shadow.gdshader")
# Sine and cosine of an eight-degree cone, rounded conservatively.
const CONE_SINE = 0.139174
const CONE_COSINE = 0.990269

var _direction = Vector3.ZERO
var _meshes: Dictionary[ArrayMesh, ArrayMesh] = {}

var _extents = PackedVector3Array()
var _slope = Vector2.INF
var dirty = true

func configure(parts: Array[Dictionary]) -> void:
	_meshes.clear()
	_extents.resize(parts.size())
	for index in parts.size():
		var part = parts[index]
		if not part.has("caster_arrays"): continue
		var box: AABB = part.mesh.get_aabb()
		var extent = box.position.abs().max(box.end.abs())
		# The view looks down onto the ground. Include the raised object's
		# entire projected footprint as well as its vertical shadow reach.
		extent.z = extent.z / FoliageChunkBuilder.GROUND_SCALE + extent.y / FoliageChunkBuilder.HEIGHT_SCALE
		_extents[index] = extent
	dirty = true

func collect(chunks: Dictionary, window: Rect2) -> Dictionary:
	var sources = []
	var origins = PackedVector3Array()
	for entry in chunks.values():
		if entry.tree_shadows.is_empty() or not entry.node.visible: continue
		sources.append(entry.tree_shadows)
		origins.append(entry.node.position)
	dirty = false
	return ChunkMeshBuffer.tree_shadow_instances(sources, origins, _extents, window, _slope)

static func supports(part: Dictionary, buffer: PackedFloat32Array) -> bool:
	if part.role != "trunk_shadow" and (part.role != "shadow" or part.material.shader != CROWN_SHADER):
		return false
	if part.shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or not part.has("caster_arrays"):
		return false
	var mesh = part.mesh as ArrayMesh
	var channels = Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FORMAT_NORMAL
	if mesh == null or mesh.get_surface_count() != 1 or (mesh.surface_get_format(0) & channels) != channels:
		return false
	# Every instance must see the same light direction in its local space.
	return ChunkMeshBuffer.upright_instances(buffer, 0.0, true)

func set_direction(toward: Vector3) -> void:
	var direction = toward.normalized()
	if _direction.dot(direction) < CONE_COSINE:
		_direction = direction
		_meshes.clear()
		dirty = true
	var sweep = Vector2.INF
	if toward.y > 0.05:
		var slope = Vector2(toward.x, toward.z / FoliageChunkBuilder.GROUND_SCALE) / toward.y
		# Round outwards so the bounds can be reused as the sun moves.
		sweep = slope.sign() * (slope.abs() * 4.0).ceil() * 0.25
	if sweep != _slope:
		_slope = sweep
		dirty = true

func facing_mesh(part: Dictionary) -> ArrayMesh:
	var source: ArrayMesh = part.mesh
	if _meshes.has(source): return _meshes[source]
	var original: Array = part.caster_arrays
	var visible = ChunkMeshBuffer.facing_triangles(original, _direction, -CONE_SINE)
	if visible.is_empty() or visible.size() == original[Mesh.ARRAY_INDEX].size():
		_meshes[source] = source
		return source
	var arrays = original.duplicate()
	arrays[Mesh.ARRAY_INDEX] = visible
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = source.custom_aabb
	_meshes[source] = mesh
	return mesh
