class_name EllipsoidShadowGeometry
extends RefCounted

# Two triangles bound each original fitted ellipsoid. The shadow fragment
# shader writes its analytic surface depth; it does not draw visible artwork.
static func compile(bundle: Dictionary, role: String, authored: bool) -> Array:
	var centers: Array[Vector3] = []
	var radii: Array[Vector3] = []
	var stem = -1
	if authored:
		var tapered = LightloomTreeGeometry.is_conifer(bundle.id)
		for primitive: Dictionary in bundle.geometry.primitives:
			if (primitive.role == "crown") != (role == "shadow"): continue
			centers.append(Vector3(primitive.center[0],primitive.center[1],primitive.center[2]))
			var radius = Vector3(primitive.radii[0],primitive.radii[1],primitive.radii[2])
			if primitive.role == "trunk":
				stem = centers.size() - 1
				var pose = LightloomTreeGeometry.stem_transform(radius, centers[stem], bundle.geometry.primitives)
				centers[stem] = pose.origin
				radius.y = pose.basis.y.y
			if role == "shadow":
				# At map scale each leaf mass retains the mean inset of the
				# sculpted crown and the narrower silhouette of a conifer.
				radius -= Vector3.ONE * 0.5 * minf(LightloomTreeGeometry.CROWN_CONTOUR, radius[radius.min_axis_index()] * 0.25)
				if tapered: radius *= Vector3(0.83, 1.0, 0.83)
			radii.append(radius)
	else:
		var material: ShaderMaterial = bundle.material
		var points: PackedVector4Array = material.get_shader_parameter("object_lobes")
		var sizes: PackedVector4Array = material.get_shader_parameter("object_lobe_radii")
		for index in range(material.get_shader_parameter("object_lobe_count")):
			centers.append(Vector3(points[index].x,points[index].y,points[index].z))
			radii.append(Vector3(sizes[index].x,sizes[index].y,sizes[index].z))
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uv = PackedVector2Array()
	var sizes = PackedFloat32Array()
	for index in range(centers.size()):
		var radius = radii[index]
		for corner in range(4):
			vertices.append(centers[index])
			normals.append(Vector3.UP)
			sizes.append_array(PackedFloat32Array([radius.x,radius.y,radius.z,float(index == stem)]))
		uv.append_array(PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.DOWN]))
	var result = []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = vertices
	result[Mesh.ARRAY_NORMAL] = normals
	result[Mesh.ARRAY_TEX_UV] = uv
	result[Mesh.ARRAY_CUSTOM0] = sizes
	result[Mesh.ARRAY_INDEX] = ChunkMeshBuffer.quad_indices(vertices.size())
	return result
