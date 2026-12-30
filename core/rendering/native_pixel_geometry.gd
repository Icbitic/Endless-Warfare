class_name NativePixelGeometry
extends RefCounted

# A fit stores depths and material IDs for the original drawing. A repaint
# keeps that fit. Only new opaque pixels need a nearby receiver. Apply this
# to the in-memory copy when saving the resource, never to the paint or to
# the source fit. Erasing and restoring a pixel must be reversible.
static func register_coverage(art: Image, geometry: Dictionary) -> void:
	var w := art.get_width()
	var count := w * art.get_height()
	var tags: Array = geometry.receiver_material
	var extra: Array[int] = []
	var removed: Array[int] = []
	for i in count:
		var drawn := art.get_pixel(i % w, i / w).a >= 0.5
		if drawn and not tags[i]: extra.append(i)
		if not drawn and tags[i]: removed.append(i)
	if not extra.is_empty():
		var closest := PackedInt32Array()
		closest.resize(count)
		closest.fill(-1)
		var queue: Array[int] = []
		for i in count:
			if tags[i]:
				closest[i] = i
				queue.append(i)
		var head := 0
		while head < queue.size():
			var i := queue[head]
			head += 1
			for j: int in [i - w, i + w, i - 1, i + 1]:
				if j < 0 or j >= count or closest[j] >= 0 or absi(j % w - i % w) > 1: continue
				closest[j] = closest[i]
				queue.append(j)
		for i in extra:
			var near := closest[i]
			assert(near >= 0)
			tags[i] = tags[near]
			geometry.receiver_heights[i] = geometry.receiver_heights[near]
			if geometry.has("normals"): geometry.normals[i] = geometry.normals[near]
	for i in removed:
		tags[i] = 0
		geometry.receiver_heights[i] = 0.0

# Assemble registered native pixel receivers and closed caster volumes.
# Call on the main thread before publishing immutable mesh data to workers.
static func pixels(art: Image, surface: Image, root: Vector2, depth_range: float, units_per_pixel: float = 1.0) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uv = PackedVector2Array()
	var cosine = cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))
	var sine = sin(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))
	for y in range(art.get_height()):
		for x in range(art.get_width()):
			var pixel = art.get_pixel(x, y)
			if pixel.a < 0.5:
				continue
			var data = surface.get_pixel(x, y)
			var height: float = data.a * depth_range
			var up: float = root.y - y - 0.5
			var point = Vector3(x + 0.5 - root.x, height, (cosine * height - up) / sine)
			var normal = (Vector3(data.r, data.g, data.b) * 2.0 - Vector3.ONE).normalized()
			for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]:
				vertices.append(point * units_per_pixel)
				normals.append(normal)
				uv.append(corner)
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = ChunkMeshBuffer.quad_indices(vertices.size())
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = mesh.get_aabb().grow(2.5)
	return mesh

static func append_volume(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, source: Mesh, transform: Transform3D) -> void:
	var arrays = source.surface_get_arrays(0)
	var normal_basis = transform.basis.inverse().transposed()
	var start = vertices.size()
	for point in arrays[Mesh.ARRAY_VERTEX]:
		vertices.append(transform * point)
	for normal in arrays[Mesh.ARRAY_NORMAL]:
		normals.append((normal_basis * normal).normalized())
	for index in arrays[Mesh.ARRAY_INDEX]:
		indices.append(start + index)

static func volume_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	if not normals.is_empty(): arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = mesh.get_aabb().grow(2.5)
	return mesh

static func transformed_mesh(source: Mesh, transform: Transform3D) -> ArrayMesh:
	var mesh = ArrayMesh.new()
	var normal_basis = transform.basis.inverse().transposed()
	for surface in range(source.get_surface_count()):
		var arrays = source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		for index in range(vertices.size()):
			vertices[index] = transform * vertices[index]
			if not normals.is_empty():
				normals[index] = (normal_basis * normals[index]).normalized()
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals if not normals.is_empty() else null
		if arrays[Mesh.ARRAY_COLOR] == null:
			# An explicit neutral colour avoids undefined COLOR inputs when an
			# imported quad has no vertex-colour channel.
			var colors = PackedColorArray()
			colors.resize(vertices.size())
			colors.fill(Color.WHITE)
			arrays[Mesh.ARRAY_COLOR] = colors
		# Materials use explicit normals rather than tangent-space normal maps.
		arrays[Mesh.ARRAY_TANGENT] = null
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = mesh.get_aabb().grow(1.0)
	return mesh
