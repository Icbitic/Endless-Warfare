class_name EllipsoidShadowGeometry
extends RefCounted

# Tie the fitted volumes together through the painted silhouette. The
# slope comes from the object's actual height and the fixed camera pitch.
# A low boulder lies back on the ground, a post stands almost upright.
static func _section(side: int, top: int, height: float) -> Transform3D:
	var unit := 1.0 / WorldTypes.PIXELS_PER_UNIT
	var rise := height / (side - top)
	var back := (unit - rise / FoliageChunkBuilder.HEIGHT_SCALE) * FoliageChunkBuilder.GROUND_SCALE
	var right := Vector3.RIGHT * unit
	var down := Vector3(0, -rise, back)
	return Transform3D(Basis(right, down, right.cross(down).normalized()), -(right * 0.5 + down) * side)

static func _corners(box: Rect2i) -> Array[Vector2i]:
	return [box.position, Vector2i(box.end.x, box.position.y), box.end, Vector2i(box.position.x, box.end.y)]

static func volumes(shapes: Array, art: Image, runs: Array[Rect2i], units_per_pixel: float) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()
	var sphere = SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 12
	sphere.rings = 6
	var height := 0.0
	for shape: Dictionary in shapes:
		var scale = Vector3(shape.radii[0], shape.radii[1], shape.radii[2]) * units_per_pixel
		var center = Vector3(shape.center[0], shape.center[1], shape.center[2]) * units_per_pixel
		height = maxf(height, center.y + scale.y)
		var pose = Transform3D(Basis.from_scale(scale), center)
		NativePixelGeometry.append_volume(vertices, normals, indices, sphere, pose)
	# The non-analytic renderer uses the same cross-section, cut into
	# opaque runs because its shared volume material has no atlas.
	if shapes.size() > 1:
		var plane := _section(art.get_width(), art.get_used_rect().position.y, height)
		for run in runs:
			var start := vertices.size()
			for point in _corners(run):
				vertices.append(plane * Vector3(point.x, point.y, 0))
				normals.append(plane.basis.z)
			indices.append_array(PackedInt32Array([start, start+1, start+2, start, start+2, start+3]))
	return NativePixelGeometry.volume_mesh(vertices, normals, indices)

# One quad per fitted volume, plus one masked quad for a compound shape.
static func compile(lobes: Dictionary, source: Dictionary, height: float) -> Array:
	var points: PackedVector4Array = lobes.centers
	var radii: PackedVector4Array = lobes.radii
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uv = PackedVector2Array()
	var sizes = PackedFloat32Array()
	for index in range(lobes.count):
		var radius = radii[index]
		for corner in range(4):
			vertices.append(Vector3(points[index].x,points[index].y,points[index].z))
			normals.append(Vector3.UP)
			sizes.append_array(PackedFloat32Array([radius.x,radius.y,radius.z,0.0]))
		uv.append_array(PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.DOWN]))
	if lobes.count > 1:
		var ink: Vector4 = source.ink
		var box := Rect2i(ink.x, ink.y, ink.z - ink.x, ink.w - ink.y)
		var plane := _section(source.side, box.position.y, height)
		for point in _corners(box):
			vertices.append(plane * Vector3(point.x, point.y, 0))
			normals.append(plane.basis.z)
			uv.append(Vector2(source.origin + point))
			sizes.append_array(PackedFloat32Array([0, 0, 0, 1]))
	var result = []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = vertices
	result[Mesh.ARRAY_NORMAL] = normals
	result[Mesh.ARRAY_TEX_UV] = uv
	result[Mesh.ARRAY_CUSTOM0] = sizes
	result[Mesh.ARRAY_INDEX] = ChunkMeshBuffer.quad_indices(vertices.size())
	return result
