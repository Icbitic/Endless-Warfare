class_name CloudMeshBuilder
extends RefCounted

# Composed masses provide a readable crown, open bays and scattered edge puffs.
# Indexed, closed volumes cast through the native light; per-puff vertex data
# lets the GPU vary their proportions and slowly evolve each cloud separately.
const FAMILIES = 3
const SEGMENTS = 32
const RINGS = 8

static func make_mesh(family: int = 0) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var centers = PackedFloat32Array()
	var indices = PackedInt32Array()
	var lobes = _lobes(family)
	for lobe_index in range(lobes.size()):
		var lobe: Array = lobes[lobe_index]
		var first = vertices.size()
		var phase = fposmod(lobe_index * 0.61803398875 + family * 0.23, 1.0)
		# Reuse vertices around each ring and share the two cap points. No
		# coincident pole triangles, cracks or duplicated animation vertices.
		for ring in range(RINGS + 1):
			for side in range(1 if ring == 0 or ring == RINGS else SEGMENTS):
				vertices.append(_point(ring, side, lobe[0], lobe[1], phase))
				centers.append_array(PackedFloat32Array([lobe[0].x, lobe[0].y, lobe[0].z, phase]))
		var bottom = vertices.size() - 1
		for side in range(SEGMENTS):
			var next = (side + 1) % SEGMENTS
			indices.append_array(PackedInt32Array([first, first + 1 + next, first + 1 + side]))
			for ring in range(RINGS - 2):
				var a = first + 1 + ring * SEGMENTS + side
				var b = first + 1 + ring * SEGMENTS + next
				indices.append_array(PackedInt32Array([a, b, a + SEGMENTS, b, b + SEGMENTS, a + SEGMENTS]))
			indices.append_array(PackedInt32Array([bottom, bottom - SEGMENTS + side, bottom - SEGMENTS + next]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_CUSTOM0] = centers
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh

static func _point(ring: int, side: int, center: Vector3, radius: Vector3, phase: float) -> Vector3:
	var latitude = ring * PI / RINGS
	var longitude = side * TAU / SEGMENTS
	# Low-frequency contour variation rounds off the old regular polygons without
	# turning their silhouette into high-frequency noise or decorative circles.
	var contour = 1.0 + sin(longitude * 3.0 + phase * TAU) * 0.045 + sin(longitude * 5.0 - phase * TAU) * 0.025
	return center + Vector3(sin(latitude) * cos(longitude) * contour, cos(latitude), sin(latitude) * sin(longitude) * contour) * radius

static func _lobes(family: int) -> Array:
	match family:
		1: # Stratocumulus: unequal crowns around open bays, with broken margins.
			return [
				[Vector3(0.29, 0.06, -0.12), Vector3(0.30, 0.12, 0.24)],
				[Vector3(-0.02, 0.10, -0.26), Vector3(0.28, 0.14, 0.22)],
				[Vector3(-0.33, 0.03, -0.20), Vector3(0.25, 0.10, 0.19)],
				[Vector3(-0.48, 0.01, 0.04), Vector3(0.22, 0.08, 0.20)],
				[Vector3(-0.18, 0.02, 0.19), Vector3(0.29, 0.10, 0.20)],
				[Vector3(0.26, 0.01, 0.23), Vector3(0.24, 0.09, 0.19)],
				[Vector3(0.55, 0.01, 0.09), Vector3(0.15, 0.07, 0.14)],
				[Vector3(-0.68, -0.02, -0.12), Vector3(0.14, 0.06, 0.10)],
				[Vector3(-0.71, -0.03, 0.16), Vector3(0.12, 0.05, 0.09)],
				[Vector3(-0.42, -0.03, 0.36), Vector3(0.10, 0.045, 0.085)],
				[Vector3(0.47, -0.02, -0.36), Vector3(0.10, 0.05, 0.08)],
			]
		2: # Wind-stretched fragments: separate unequal crowns and trailing scud.
			return [
				[Vector3(0.35, 0.05, -0.12), Vector3(0.25, 0.11, 0.18)],
				[Vector3(0.06, 0.09, -0.23), Vector3(0.22, 0.13, 0.17)],
				[Vector3(0.34, 0.01, 0.15), Vector3(0.17, 0.07, 0.13)],
				[Vector3(-0.27, 0.02, 0.08), Vector3(0.28, 0.09, 0.16)],
				[Vector3(-0.04, 0.03, 0.22), Vector3(0.18, 0.08, 0.13)],
				[Vector3(-0.48, -0.01, -0.08), Vector3(0.17, 0.06, 0.11)],
				[Vector3(-0.68, -0.03, 0.09), Vector3(0.15, 0.05, 0.075)],
				[Vector3(-0.92, -0.04, 0.20), Vector3(0.10, 0.04, 0.055)],
				[Vector3(-0.65, -0.03, -0.27), Vector3(0.12, 0.045, 0.065)],
				[Vector3(-0.33, -0.04, 0.36), Vector3(0.09, 0.04, 0.06)],
			]
		_: # Cumulus: broad central towers, scalloped shoulders and loose edge puffs.
			return [
				[Vector3(-0.24, 0.04, -0.06), Vector3(0.22, 0.11, 0.19)],
				[Vector3(-0.03, 0.13, -0.19), Vector3(0.29, 0.16, 0.25)],
				[Vector3(0.23, 0.11, -0.13), Vector3(0.25, 0.14, 0.21)],
				[Vector3(0.41, 0.04, 0.02), Vector3(0.19, 0.10, 0.17)],
				[Vector3(0.12, 0.03, 0.13), Vector3(0.29, 0.12, 0.22)],
				[Vector3(-0.14, 0.01, 0.16), Vector3(0.19, 0.09, 0.16)],
				[Vector3(-0.42, -0.01, 0.11), Vector3(0.19, 0.07, 0.105)],
				[Vector3(-0.67, -0.03, 0.17), Vector3(0.11, 0.05, 0.075)],
				[Vector3(-0.34, -0.02, -0.29), Vector3(0.12, 0.06, 0.11)],
				[Vector3(0.51, -0.01, -0.20), Vector3(0.10, 0.05, 0.085)],
				[Vector3(-0.30, -0.03, 0.36), Vector3(0.105, 0.045, 0.08)],
			]
