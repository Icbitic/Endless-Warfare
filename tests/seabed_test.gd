extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SEABED: " + message)

func _initialize() -> void:
	var visuals = TileVisuals.new()
	var atlas = visuals.seabed_atlas.get_image()
	check(atlas.get_size() == Vector2i(144, 144), "all rounded material combinations share one small immutable atlas")
	# Test the authored levels through the same RGBA8 encoding. Godot versions
	# differ on whether half-byte values round up or truncate.
	var tones = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	tones.set_pixel(0, 0, Color(0.25, 0.5, 1.0))
	var levels = tones.get_data()
	var discrete = true
	var admitted = true
	for d in range(3):
		for c in range(3):
			for b in range(3):
				for a in range(3):
					var materials = [a, b, c, d]
					for y in range(16):
						for x in range(16):
							var value = _pixel(atlas, a, b, c, d, x, y)
							discrete = discrete and value in [0, levels[1], 255]
							admitted = admitted and roundi(value / 127.5) in materials
	check(discrete and admitted, "81 corner combinations contain only discrete requested materials, without blends or a third-material fringe")
	var horizontal = true
	var vertical = true
	for a in range(3):
		for b in range(3):
			for c in range(3):
				for d in range(3):
					for e in range(3):
						for f in range(3):
							for pixel in range(16):
								horizontal = horizontal and _pixel(atlas, a, b, c, d, 15, pixel) == _pixel(atlas, b, e, d, f, 0, pixel)
								vertical = vertical and _pixel(atlas, a, b, c, d, pixel, 15) == _pixel(atlas, c, d, e, f, pixel, 0)
	check(horizontal and vertical, "all matching tile edges stitch without false material seams")
	var rounded = 0
	for y in range(16):
		for x in range(16):
			var quadrant = 0 if x < 8 and y < 8 else 255
			rounded += int(_pixel(atlas, 0, 2, 2, 2, x, y) != quadrant)
	check(rounded > 0 and rounded < 128, "a single sand corner has a rounded native-pixel silhouette instead of a square block")
	var transitions = true
	var painted = 0
	for y in range(144):
		for x in range(144):
			var pixel = atlas.get_pixel(x, y)
			transitions = transitions and roundi(pixel.a * 255.0) in [0, levels[0], levels[1]]
			painted += int(pixel.a > 0.0)
	check(transitions and painted > 100, "seabed boundaries have two fixed painted transition tones, without alpha gradients")
	var widths: Array[int] = []
	var quiet = true
	var tide = SeabedTiles.key(0, 2, 0, 2)
	for y in range(16):
		var width = 0
		for x in range(16):
			width += int(_pixel(atlas, 0, 2, 0, 2, x, y) == 0)
			quiet = quiet and (x >= 7 or _pixel(atlas, 0, 2, 0, 2, x, y) == 0)
			quiet = quiet and (x < 9 or _pixel(atlas, 0, 2, 0, 2, x, y) == 255)
			var distance = atlas.get_pixel(tide % 9 * 16 + x, tide / 9 * 16 + y).g
			quiet = quiet and (distance > 0.5) == (x < 8)
		widths.append(width)
	check(widths.min() == 7 and widths.max() == 9 and quiet, "one-pixel material teeth vary a straight join while interiors and the clean tide mask stay quiet")
	var field = PackedByteArray()
	field.resize(34 * 34 * 4)
	for index in range(34 * 34):
		field[index * 4] = roundi(sqrt(13.2 / 128.0) * 255.0)
		field[index * 4 + 1] = 255
	var heights = PackedFloat32Array()
	heights.resize(WaterSurfaceBuilder.INPUT_SIZE * WaterSurfaceBuilder.INPUT_SIZE)
	heights.fill(-13.2)
	var ponds = PackedByteArray()
	ponds.resize(heights.size())
	var started = Time.get_ticks_usec()
	for coords in [Vector2i.ZERO, Vector2i(-1, -1), Vector2i(31249990, -31249990)]:
		var first = SeabedTiles.build(field, _gradient(coords), ponds)
		var right = SeabedTiles.build(field, _gradient(coords + Vector2i.RIGHT), ponds)
		var down = SeabedTiles.build(field, _gradient(coords + Vector2i.DOWN), ponds)
		check(first.size() == 1089, "seabed keys use a fixed 1089-byte chunk field")
		var seam = true
		for index in range(33):
			seam = seam and first[index * 33 + 32] == right[index * 33]
			seam = seam and first[32 * 33 + index] == down[index]
		check(seam, "tile keys agree across both chunk seams at signed and distant coordinates")
		check(first == SeabedTiles.build(field, _gradient(coords), ponds), "worker rebuilds cannot change the seabed")
	check(SeabedTiles.build(field, heights, ponds).count(40) == 1089, "a flat depth field is one coherent substrate without random seed patches")
	heights.fill(-48.0)
	heights[33 * WaterSurfaceBuilder.INPUT_SIZE + 33] = -2.0
	var filtered = SeabedTiles.build(field, heights, ponds)
	check(filtered.count(80) == filtered.size(), "a single shallow sample cannot create a light seabed fleck in deep water")
	heights.fill(-48.0)
	for y in range(WaterSurfaceBuilder.INPUT_SIZE):
		for x in [32, 33]:
			heights[y * WaterSurfaceBuilder.INPUT_SIZE + x] = -2.0
	filtered = SeabedTiles.build(field, heights, ponds)
	check(filtered.count(80) == filtered.size(), "a two-cell depth streak cannot produce a thin seabed stripe")
	for y in range(WaterSurfaceBuilder.INPUT_SIZE):
		for x in range(WaterSurfaceBuilder.INPUT_SIZE):
			heights[y * WaterSurfaceBuilder.INPUT_SIZE + x] = -48.0 if (x + y) % 2 else -2.0
	filtered = SeabedTiles.build(field, heights, ponds)
	check(filtered.count(40) == filtered.size(), "alternating shallow/deep cell noise becomes one quiet silt patch")
	print("SEABED_RESULT: ", "PASS" if failures == 0 else "FAIL", "; 15 fields_ms=", (Time.get_ticks_usec() - started) / 1000.0)
	quit(0 if failures == 0 else 1)

func _pixel(atlas: Image, a: int, b: int, c: int, d: int, x: int, y: int) -> int:
	var id = SeabedTiles.key(a, b, c, d)
	return roundi(atlas.get_pixel(id % 9 * 16 + x, id / 9 * 16 + y).r * 255.0)

func _gradient(coords: Vector2i) -> PackedFloat32Array:
	var heights = PackedFloat32Array()
	heights.resize(WaterSurfaceBuilder.INPUT_SIZE * WaterSurfaceBuilder.INPUT_SIZE)
	for y in range(WaterSurfaceBuilder.INPUT_SIZE):
		for x in range(WaterSurfaceBuilder.INPUT_SIZE):
			var pos = coords * 32 + Vector2i(x, y) - Vector2i.ONE * WaterSurfaceBuilder.HALO
			# Integer reduction preserves the varied global field at distant cells.
			var phase = float(pos.x % 256) / 256.0 * TAU + float(pos.y % 512) / 512.0 * TAU
			heights[y * WaterSurfaceBuilder.INPUT_SIZE + x] = -(25.0 + sin(phase) * 20.0)
	return heights
