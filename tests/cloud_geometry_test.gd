extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("CLOUD_GEOMETRY: " + message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for family in range(CloudMeshBuilder.FAMILIES):
		var arrays = CloudMeshBuilder.make_mesh(family).surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var centers: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		var edges: Dictionary[Vector2i, int] = {}
		var directions: Dictionary[Vector2i, int] = {}
		var valid_faces = true
		for start in range(0, indices.size(), 3):
			var a = indices[start]
			var b = indices[start + 1]
			var c = indices[start + 2]
			var normal = (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a])
			var center = Vector3(centers[a * 4], centers[a * 4 + 1], centers[a * 4 + 2])
			valid_faces = valid_faces and normal.length_squared() > 1e-12 and normal.dot(vertices[a] - center) > 0.0
			for pair in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
				var edge = Vector2i(mini(pair.x, pair.y), maxi(pair.x, pair.y))
				edges[edge] = edges.get(edge, 0) + 1
				directions[edge] = directions.get(edge, 0) + (1 if pair.x < pair.y else -1)
		var closed = true
		for edge in edges:
			closed = closed and edges[edge] == 2 and directions[edge] == 0
		check(valid_faces and closed, "family %d has consistently wound, nondegenerate closed puff volumes" % family)
		check(centers.size() == vertices.size() * 4 and vertices.size() * 2 < indices.size(), "family %d shares indexed vertices and per-puff motion data" % family)
		check(vertices.size() < 2600 and indices.size() / 3 < 5000, "family %d stays within the shadow-caster geometry budget" % family)
	var layer = CloudLayer.new()
	root.add_child(layer)
	layer.bind_seed(29)
	var first: Array[PackedFloat32Array] = []
	var sizes: Array[float] = []
	var count = 0
	for batch in layer.instances:
		first.append(batch.buffer)
		count += batch.instance_count
		for index in range(batch.instance_count):
			sizes.append(batch.buffer[index * FoliageChunkBuilder.INSTANCE_FLOATS])
	check(count == 64 and sizes.max() / sizes.min() > 2.0, "a bounded sky field contains varied cloud sizes")
	layer.bind_seed(30)
	var different = false
	for family in range(layer.instances.size()):
		different = different or first[family] != layer.instances[family].buffer
	check(different, "world seed changes the cloud layout and shape inputs")
	layer.bind_seed(29)
	for family in range(layer.instances.size()):
		check(first[family] == layer.instances[family].buffer, "recreating a sky field preserves every instance input")
	var weather_period = float(CloudLayer.BASE_PERIOD / CloudLayer.SPACING / 2)
	for point in [Vector2(0.25, 1.75), Vector2(-0.25, -1.5), Vector2(3.75, 0.5)]:
		check(is_equal_approx(CloudLayer._weather(point, 29), CloudLayer._weather(point + Vector2(weather_period, -weather_period), 29)), "weather grouping has no field-boundary seam")
	layer.queue_free()
	print("CLOUD_GEOMETRY_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
