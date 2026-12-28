class_name CloudMeshBuilder
extends RefCounted

# A closed, joined envelope keeps the composed cloud masses but rounds their
# intersections. Shared vertices retain a watertight silhouette during motion.
const FAMILIES = 4
const JOIN_RADIUS = 0.055
static var _shapes: Dictionary = {}

static func make_mesh(family: int = 0) -> ArrayMesh:
	if not _shapes.has(family): _shapes[family] = _shape(family)
	var shape: Array = _shapes[family]
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = shape[0]
	arrays[Mesh.ARRAY_CUSTOM0] = shape[1]
	arrays[Mesh.ARRAY_INDEX] = shape[2]
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh

static func _shape(family: int) -> Array:
	var vertices = PackedVector3Array()
	var centers = PackedFloat32Array()
	var indices = PackedInt32Array()
	var lobes = _lobes(family)
	var bounds = AABB(lobes[0][0]-lobes[0][1],lobes[0][1]*2.0)
	for lobe in lobes: bounds = bounds.merge(AABB(lobe[0]-lobe[1],lobe[1]*2.0))
	bounds = bounds.grow(JOIN_RADIUS*2.0)
	var step = Vector3(0.07,0.06,0.07)
	var cells = Vector3i((bounds.size/step).ceil())
	var points = PackedVector3Array()
	var distances = PackedFloat32Array()
	for z in range(cells.z+1):
		for y in range(cells.y+1):
			for x in range(cells.x+1):
				var point = bounds.position+Vector3(x,y,z)*step
				points.append(point)
				var distance = _distance(point,lobes)
				distances.append(0.0 if absf(distance) < 0.0002 else distance)
	var edge_vertices = {}
	var row = cells.x+1
	var sheet = row*(cells.y+1)
	for z in range(cells.z):
		for y in range(cells.y):
			for x in range(cells.x):
				var first = z*sheet+y*row+x
				var cube = [first,first+1,first+row,first+row+1,
					first+sheet,first+sheet+1,first+sheet+row,first+sheet+row+1]
				# Consistent shared face diagonals weld neighbouring cells exactly.
				for tetra in [[0,1,3,7],[0,3,2,7],[0,2,6,7],[0,6,4,7],[0,4,5,7],[0,5,1,7]]:
					var inside = []
					var outside = []
					for corner in tetra:
						var id: int = cube[corner]
						if distances[id] < 0.0: inside.append(id)
						else: outside.append(id)
					if inside.is_empty() or outside.is_empty(): continue
					var direction = points[outside[0]]-points[inside[0]]
					if inside.size() == 1 or outside.size() == 1:
						var single: Array = inside if inside.size() == 1 else outside
						var other: Array = outside if inside.size() == 1 else inside
						var triangle = []
						for end in other:
							triangle.append(_edge_vertex(single[0],end,points,distances,vertices,edge_vertices))
						_face(triangle[0],triangle[1],triangle[2],direction,vertices,indices)
					else:
						var a = _edge_vertex(inside[0],outside[0],points,distances,vertices,edge_vertices)
						var b = _edge_vertex(inside[0],outside[1],points,distances,vertices,edge_vertices)
						var c = _edge_vertex(inside[1],outside[0],points,distances,vertices,edge_vertices)
						var d = _edge_vertex(inside[1],outside[1],points,distances,vertices,edge_vertices)
						_face(a,b,d,direction,vertices,indices)
						_face(a,d,c,direction,vertices,indices)
	var anchor: Vector3 = lobes[0][0]
	for index in range(vertices.size()):
		centers.append_array(PackedFloat32Array([anchor.x,anchor.y,anchor.z,fposmod(family*0.23,1.0)]))
	return [vertices,centers,indices]

static func _edge_vertex(a: int, b: int, points: PackedVector3Array, distances: PackedFloat32Array,
		vertices: PackedVector3Array, edges: Dictionary) -> int:
	var key = Vector2i(a,a) if distances[a] == 0.0 else (Vector2i(b,b) if distances[b] == 0.0 else Vector2i(mini(a,b),maxi(a,b)))
	if edges.has(key): return edges[key]
	var index = vertices.size()
	vertices.append(points[a].lerp(points[b],distances[a]/(distances[a]-distances[b])))
	edges[key] = index
	return index

static func _face(a: int, b: int, c: int, outward: Vector3, vertices: PackedVector3Array, indices: PackedInt32Array) -> void:
	if a == b or b == c or a == c: return
	var normal = (vertices[b]-vertices[a]).cross(vertices[c]-vertices[a])
	if normal.dot(outward) < 0.0: indices.append_array(PackedInt32Array([a,c,b]))
	else: indices.append_array(PackedInt32Array([a,b,c]))

static func _lobe_distance(point: Vector3, lobe: Array) -> float:
	var radius: Vector3 = lobe[1]
	return (((point-lobe[0])/radius).length()-1.0)*minf(radius.x,minf(radius.y,radius.z))

static func _distance(point: Vector3, lobes: Array) -> float:
	var distance = INF
	for lobe in lobes:
		var next = _lobe_distance(point,lobe)
		var blend = maxf(JOIN_RADIUS-absf(distance-next),0.0)/JOIN_RADIUS
		distance = minf(distance,next)-blend*blend*JOIN_RADIUS*0.25
	return distance

static func _lobes(family: int) -> Array:
	# Broad overlapping cores carry each mass. Smaller shoulders interrupt its
	# perimeter, without a chain of equal puffs drawing a U, hook or tube.
	match family:
		1: # Broken stratocumulus, with an off-centre opening along one flank.
			return [
				[Vector3(-0.18, 0.07, -0.08), Vector3(0.40, 0.14, 0.26)],
				[Vector3(0.20, 0.08, -0.13), Vector3(0.35, 0.15, 0.24)],
				[Vector3(0.43, 0.04, -0.03), Vector3(0.25, 0.10, 0.21)],
				[Vector3(-0.48, 0.02, 0.03), Vector3(0.23, 0.09, 0.20)],
				[Vector3(-0.30, 0.02, 0.20), Vector3(0.22, 0.08, 0.14)],
				[Vector3(0.31, 0.02, 0.18), Vector3(0.24, 0.09, 0.16)],
				[Vector3(0.09, 0.00, 0.08), Vector3(0.24, 0.08, 0.13)],
				[Vector3(-0.57, -0.02, -0.19), Vector3(0.16, 0.07, 0.11)],
				[Vector3(-0.61, -0.02, 0.09), Vector3(0.13, 0.055, 0.10)],
				[Vector3(0.54, -0.02, -0.23), Vector3(0.14, 0.06, 0.11)],
				[Vector3(0.04, -0.02, -0.38), Vector3(0.20, 0.06, 0.10)],
			]
		2: # A piled windward head, tapering into a low uneven trailing shelf.
			return [
				[Vector3(0.24, 0.09, -0.04), Vector3(0.37, 0.16, 0.25)],
				[Vector3(0.43, 0.04, 0.12), Vector3(0.23, 0.11, 0.18)],
				[Vector3(0.00, 0.06, -0.13), Vector3(0.33, 0.12, 0.21)],
				[Vector3(-0.24, 0.02, -0.07), Vector3(0.32, 0.08, 0.15)],
				[Vector3(-0.22, 0.01, 0.14), Vector3(0.27, 0.07, 0.14)],
				[Vector3(-0.46, -0.01, 0.05), Vector3(0.25, 0.07, 0.17)],
				[Vector3(-0.56, -0.02, -0.02), Vector3(0.23, 0.055, 0.13)],
				[Vector3(-0.72, -0.03, 0.03), Vector3(0.15, 0.05, 0.09)],
				[Vector3(-0.65, -0.02, 0.10), Vector3(0.12, 0.045, 0.09)],
				[Vector3(-0.20, -0.02, -0.27), Vector3(0.21, 0.06, 0.09)],
				[Vector3(0.49, -0.01, -0.20), Vector3(0.15, 0.07, 0.11)],
			]
		3: # An asymmetric piled cluster, broad at the centre with a broken skirt.
			return [
				[Vector3(-0.12, 0.12, -0.07), Vector3(0.39, 0.18, 0.29)],
				[Vector3(-0.39, 0.05, 0.02), Vector3(0.25, 0.11, 0.23)],
				[Vector3(-0.16, 0.04, 0.18), Vector3(0.30, 0.11, 0.19)],
				[Vector3(0.19, 0.08, 0.10), Vector3(0.30, 0.14, 0.23)],
				[Vector3(0.42, 0.03, 0.02), Vector3(0.23, 0.09, 0.19)],
				[Vector3(0.27, 0.03, -0.20), Vector3(0.24, 0.10, 0.18)],
				[Vector3(0.46, -0.01, -0.17), Vector3(0.15, 0.06, 0.12)],
				[Vector3(-0.47, 0.00, -0.26), Vector3(0.18, 0.07, 0.14)],
				[Vector3(-0.56, -0.02, 0.15), Vector3(0.15, 0.06, 0.12)],
				[Vector3(0.09, -0.02, 0.35), Vector3(0.18, 0.05, 0.09)],
				[Vector3(-0.02, -0.02, -0.36), Vector3(0.19, 0.06, 0.10)],
			]
		_: # Cumulus: a solid central tower and unequal scalloped shoulders.
			return [
				[Vector3(-0.06, 0.13, -0.05), Vector3(0.41, 0.19, 0.29)],
				[Vector3(0.24, 0.10, -0.14), Vector3(0.29, 0.15, 0.24)],
				[Vector3(-0.36, 0.04, 0.02), Vector3(0.26, 0.12, 0.24)],
				[Vector3(0.42, 0.04, 0.06), Vector3(0.23, 0.10, 0.20)],
				[Vector3(0.02, 0.04, 0.20), Vector3(0.32, 0.11, 0.21)],
				[Vector3(-0.29, 0.01, 0.24), Vector3(0.20, 0.08, 0.14)],
				[Vector3(0.31, 0.00, 0.28), Vector3(0.17, 0.07, 0.13)],
				[Vector3(-0.55, -0.02, 0.05), Vector3(0.17, 0.07, 0.13)],
				[Vector3(-0.31, 0.00, -0.32), Vector3(0.20, 0.07, 0.13)],
				[Vector3(0.51, -0.02, -0.14), Vector3(0.13, 0.06, 0.10)],
				[Vector3(-0.04, -0.02, 0.38), Vector3(0.17, 0.055, 0.11)],
			]
