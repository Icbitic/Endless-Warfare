class_name CloudMeshBuilder
extends RefCounted

# A rounded, asymmetric volume, not a flat darkness mask. Native directional
# shadows project the overlapping masses onto receivers at their own height.
static func make_mesh() -> ArrayMesh:
	var vertices = PackedVector3Array()
	var lobes = [
		[Vector3(-0.25, 0.02, -0.02), Vector3(0.26, 0.14, 0.24)],
		[Vector3(0.05, 0.09, -0.08), Vector3(0.35, 0.20, 0.31)],
		[Vector3(0.30, 0.04, 0.10), Vector3(0.24, 0.16, 0.24)],
		[Vector3(-0.02, -0.02, 0.18), Vector3(0.38, 0.14, 0.23)],
	]
	for lobe in lobes:
		for ring in range(3):
			for side in range(8):
				var a = _point(ring, side, lobe[0], lobe[1])
				var b = _point(ring, side + 1, lobe[0], lobe[1])
				var c = _point(ring + 1, side, lobe[0], lobe[1])
				var d = _point(ring + 1, side + 1, lobe[0], lobe[1])
				if ring > 0:
					vertices.append_array(PackedVector3Array([a, b, c]))
				if ring < 2:
					vertices.append_array(PackedVector3Array([b, d, c]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _point(ring: int, side: int, center: Vector3, radius: Vector3) -> Vector3:
	var latitude = ring * PI / 3.0
	var longitude = side * TAU / 8.0
	return center + Vector3(sin(latitude) * cos(longitude), cos(latitude), sin(latitude) * sin(longitude)) * radius
