class_name CloudMeshBuilder
extends RefCounted

# Authored massing gives each family a readable head, scalloped edges and an
# upwind tail. Closed volumes still cast through the native directional light.
const FAMILIES = 3
const SEGMENTS = 12
const RINGS = 4

static func make_mesh(family: int = 0) -> ArrayMesh:
	var vertices = PackedVector3Array()
	for lobe in _lobes(family):
		for ring in range(RINGS):
			for side in range(SEGMENTS):
				var a = _point(ring, side, lobe[0], lobe[1])
				var b = _point(ring, side + 1, lobe[0], lobe[1])
				var c = _point(ring + 1, side, lobe[0], lobe[1])
				var d = _point(ring + 1, side + 1, lobe[0], lobe[1])
				if ring > 0:
					vertices.append_array(PackedVector3Array([a, b, c]))
				if ring < RINGS - 1:
					vertices.append_array(PackedVector3Array([b, d, c]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _point(ring: int, side: int, center: Vector3, radius: Vector3) -> Vector3:
	var latitude = ring * PI / RINGS
	var longitude = side * TAU / SEGMENTS
	return center + Vector3(sin(latitude) * cos(longitude), cos(latitude), sin(latitude) * sin(longitude)) * radius

static func _lobes(family: int) -> Array:
	match family:
		1: # Long bank: a curved chain of unequal puffs with a narrow tail.
			return [
				[Vector3(0.34, 0.04, 0.02), Vector3(0.27, 0.12, 0.24)],
				[Vector3(0.12, 0.09, -0.16), Vector3(0.23, 0.15, 0.22)],
				[Vector3(-0.16, 0.06, -0.12), Vector3(0.28, 0.12, 0.20)],
				[Vector3(-0.36, 0.02, 0.05), Vector3(0.25, 0.10, 0.18)],
				[Vector3(0.06, 0.02, 0.15), Vector3(0.28, 0.10, 0.20)],
				[Vector3(-0.58, -0.01, 0.17), Vector3(0.20, 0.07, 0.13)],
				[Vector3(-0.81, -0.03, 0.21), Vector3(0.15, 0.05, 0.085)],
				[Vector3(-1.01, -0.04, 0.17), Vector3(0.095, 0.04, 0.055)],
			]
		2: # Broken wisps: two connected crowns, an open bay and detached tail.
			return [
				[Vector3(0.27, 0.04, -0.13), Vector3(0.22, 0.12, 0.20)],
				[Vector3(0.06, 0.10, -0.20), Vector3(0.24, 0.14, 0.20)],
				[Vector3(0.31, 0.01, 0.12), Vector3(0.18, 0.08, 0.17)],
				[Vector3(-0.24, 0.02, 0.08), Vector3(0.26, 0.10, 0.18)],
				[Vector3(-0.07, 0.04, 0.17), Vector3(0.18, 0.10, 0.15)],
				[Vector3(-0.43, -0.01, -0.02), Vector3(0.17, 0.07, 0.13)],
				[Vector3(-0.62, -0.03, 0.10), Vector3(0.13, 0.05, 0.08)],
				[Vector3(-0.85, -0.04, 0.16), Vector3(0.085, 0.04, 0.055)],
			]
		_: # Cumulus: a broad crown and smaller, tapering upwind scallops.
			return [
				[Vector3(-0.24, 0.04, -0.06), Vector3(0.22, 0.11, 0.19)],
				[Vector3(-0.03, 0.13, -0.19), Vector3(0.29, 0.16, 0.25)],
				[Vector3(0.23, 0.11, -0.13), Vector3(0.25, 0.14, 0.21)],
				[Vector3(0.41, 0.04, 0.02), Vector3(0.19, 0.10, 0.17)],
				[Vector3(0.12, 0.03, 0.13), Vector3(0.29, 0.12, 0.22)],
				[Vector3(-0.14, 0.01, 0.16), Vector3(0.19, 0.09, 0.16)],
				[Vector3(-0.42, -0.01, 0.11), Vector3(0.19, 0.07, 0.105)],
				[Vector3(-0.67, -0.03, 0.17), Vector3(0.11, 0.05, 0.075)],
			]
