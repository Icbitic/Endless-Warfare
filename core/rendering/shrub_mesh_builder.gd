class_name ShrubMeshBuilder
extends RefCounted

# A shared cluster of broad leaf masses. Large facets and a small palette read
# as pixel art after native-resolution rasterization, without noisy leaf dots.
static func make_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var tags = PackedVector2Array()
	var lobes = [
		[Vector3(-0.24, 0.40, 0.03), Vector3(0.30, 0.27, 0.30), 0.94],
		[Vector3(0.26, 0.45, 0.06), Vector3(0.32, 0.30, 0.29), 1.0],
		[Vector3(-0.06, 0.62, -0.10), Vector3(0.32, 0.30, 0.28), 1.04],
		[Vector3(-0.06, 0.32, 0.24), Vector3(0.38, 0.25, 0.24), 0.98],
		[Vector3(0.08, 0.48, -0.22), Vector3(0.29, 0.28, 0.25), 1.0],
	]
	for lobe in lobes:
		var center: Vector3 = lobe[0]
		var radius: Vector3 = lobe[1]
		var tag = Vector2(lobe[2], 1.0)
		for ring in range(4):
			for side in range(8):
				var a = _sphere_point(ring, side, center, radius)
				var b = _sphere_point(ring, side + 1, center, radius)
				var c = _sphere_point(ring + 1, side, center, radius)
				var d = _sphere_point(ring + 1, side + 1, center, radius)
				_triangle(a, b, c, center, tag, vertices, normals, tags)
				_triangle(b, d, c, center, tag, vertices, normals, tags)
	# The woody centre anchors the foliage. It stays fixed while crowns bend.
	for side in range(6):
		var angle = side * TAU / 6.0
		var next = (side + 1) * TAU / 6.0
		var a = Vector3(cos(angle) * 0.035, 0.0, sin(angle) * 0.035)
		var b = Vector3(cos(next) * 0.035, 0.0, sin(next) * 0.035)
		_triangle(a, b, a + Vector3.UP * 0.4, Vector3(0, 0.2, 0), Vector2(1, 0), vertices, normals, tags)
		_triangle(b, b + Vector3.UP * 0.4, a + Vector3.UP * 0.4, Vector3(0, 0.2, 0), Vector2(1, 0), vertices, normals, tags)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = tags
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func make_shadow_mesh() -> ArrayMesh:
	# One coherent woody/leaf volume sits inside the five visible leaf masses.
	# Intersecting, nearly coincident crown facets are poor shadow-map casters:
	# refitting the atlas during zoom makes them shadow each other differently.
	# An interior hull keeps cast shadows and external reception in the real
	# light pipeline without turning the crown into a self-shadow acne pattern.
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var tags = PackedVector2Array()
	var center = Vector3(0.0, 0.40, 0.0)
	var radius = Vector3(0.32, 0.27, 0.24)
	for ring in range(4):
		for side in range(8):
			var a = _sphere_point(ring, side, center, radius)
			var b = _sphere_point(ring, side + 1, center, radius)
			var c = _sphere_point(ring + 1, side, center, radius)
			var d = _sphere_point(ring + 1, side + 1, center, radius)
			_triangle(a, b, c, center, Vector2(1, 1), vertices, normals, tags)
			_triangle(b, d, c, center, Vector2(1, 1), vertices, normals, tags)
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = tags
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _sphere_point(ring: int, side: int, center: Vector3, radius: Vector3) -> Vector3:
	var latitude = ring * PI / 4.0
	var longitude = side * TAU / 8.0 + 0.2
	return center + Vector3(sin(latitude) * cos(longitude), cos(latitude), sin(latitude) * sin(longitude)) * radius

static func _triangle(a: Vector3, b: Vector3, c: Vector3, center: Vector3, tag: Vector2, vertices: PackedVector3Array, normals: PackedVector3Array, tags: PackedVector2Array) -> void:
	var normal = (b - a).cross(c - a)
	if normal.length_squared() < 0.0000001:
		return
	normal = normal.normalized()
	if normal.dot((a + b + c) / 3.0 - center) < 0:
		normal = -normal
	vertices.append_array(PackedVector3Array([a, b, c]))
	normals.append_array(PackedVector3Array([normal, normal, normal]))
	tags.append_array(PackedVector2Array([tag, tag, tag]))
