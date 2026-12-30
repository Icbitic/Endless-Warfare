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
		var signed_volume = 0.0
		for start in range(0, indices.size(), 3):
			var a = indices[start]
			var b = indices[start + 1]
			var c = indices[start + 2]
			var normal = (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a])
			valid_faces = valid_faces and normal.length_squared() > 1e-16
			signed_volume += vertices[a].dot(vertices[b].cross(vertices[c]))/6.0
			for pair in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
				var edge = Vector2i(mini(pair.x, pair.y), maxi(pair.x, pair.y))
				edges[edge] = edges.get(edge, 0) + 1
				directions[edge] = directions.get(edge, 0) + (1 if pair.x < pair.y else -1)
		var closed = true
		for edge in edges:
			closed = closed and edges[edge] == 2 and directions[edge] == 0
		check(valid_faces and closed and signed_volume > 0.0, "family %d has a consistently wound, nondegenerate closed cloud envelope" % family)
		check(centers.size() == vertices.size() * 4 and vertices.size() * 2 < indices.size(), "family %d shares indexed vertices and one coherent motion anchor" % family)
		var neighbours = {}
		for edge in edges:
			if not neighbours.has(edge.x): neighbours[edge.x] = []
			if not neighbours.has(edge.y): neighbours[edge.y] = []
			neighbours[edge.x].append(edge.y)
			neighbours[edge.y].append(edge.x)
		var reached = {0:true}
		var queue = [0]
		var cursor = 0
		while cursor < queue.size():
			for next in neighbours[queue[cursor]]:
				if reached.has(next): continue
				reached[next] = true
				queue.append(next)
			cursor += 1
		check(reached.size() == vertices.size(), "family %d is one connected surface, not intersecting independent puff shells" % family)
		check(vertices.size() < 2600 and indices.size() / 3 < 5000, "family %d stays within the shadow-caster geometry budget" % family)
	var layer = CloudLayer.new()
	root.add_child(layer)
	# Inspect the complete authored pool before exercising active-root filtering.
	layer.set_parameter("cloud_active_instance_filter", false)
	layer.bind_seed(29)
	var first: Array[PackedFloat32Array] = []
	var sizes: Array[float] = []
	var count = 0
	for batch in layer.instances:
		first.append(batch.buffer)
		count += batch.instance_count
		for index in range(batch.instance_count):
			sizes.append(batch.buffer[index * CloudLayer.INSTANCE_FLOATS])
	check(count == 64 and sizes.max() / sizes.min() > 2.0, "a bounded sky field contains varied cloud sizes")
	layer.bind_seed(30)
	var different = false
	for family in range(layer.instances.size()):
		different = different or first[family] != layer.instances[family].buffer
	check(different, "world seed changes the cloud layout and shape inputs")
	layer.bind_seed(29)
	for family in range(layer.instances.size()):
		check(first[family] == layer.instances[family].buffer, "recreating a sky field preserves every instance input")
	# At a frozen clock every root in the centre field is within bounds.
	# Count actual draw instances, including re-selection on weather changes.
	var sky = Rect2(Vector2.ZERO,Vector2.ONE*layer.period())
	layer.set_parameter("animation_time", 0.0)
	layer.set_parameter("cloud_sun_slope", Vector2.ZERO)
	layer.set_parameter("cloud_active_instance_filter", true)
	layer.sync_region(sky)
	var original = layer.pose_cache
	var filtered = 0
	for view in layer.fields[Vector2i.ZERO].get_children():
		filtered += view.multimesh.visible_instance_count
	check(filtered > 0 and filtered < count, "inactive roots are excluded from GPU submission")
	layer.set_parameter("cloud_coverage", 1.0)
	layer.sync_region(sky)
	var full = 0
	for view in layer.fields[Vector2i.ZERO].get_children():
		full += view.multimesh.visible_instance_count
	check(full == count and layer.pose_cache == original, "overcast restores all roots without rebuilding the sky")
	var weather_period = float(CloudLayer.BASE_PERIOD / CloudLayer.SPACING / 2)
	for point in [Vector2(0.25, 1.75), Vector2(-0.25, -1.5), Vector2(3.75, 0.5)]:
		check(is_equal_approx(CloudLayer._weather(point, 29), CloudLayer._weather(point + Vector2(weather_period, -weather_period), 29)), "weather grouping has no field-boundary seam")
	layer.queue_free()
	print("CLOUD_GEOMETRY_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
