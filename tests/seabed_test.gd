extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SEABED: " + message)

func _initialize() -> void:
	var visuals = TileVisuals.new()
	var atlas = visuals.seabed_atlas.get_image()
	check(atlas.get_size() == Vector2i(72, 72), "all rounded material combinations share one small immutable atlas")
	var discrete = true
	var admitted = true
	for d in range(3):
		for c in range(3):
			for b in range(3):
				for a in range(3):
					var materials = [a, b, c, d]
					for y in range(8):
						for x in range(8):
							var value = _pixel(atlas, a, b, c, d, x, y)
							discrete = discrete and value in [0, 127, 255]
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
							for pixel in range(8):
								horizontal = horizontal and _pixel(atlas, a, b, c, d, 7, pixel) == _pixel(atlas, b, e, d, f, 0, pixel)
								vertical = vertical and _pixel(atlas, a, b, c, d, pixel, 7) == _pixel(atlas, c, d, e, f, pixel, 0)
	check(horizontal and vertical, "all matching tile edges stitch without false material seams")
	var rounded = 0
	for y in range(8):
		for x in range(8):
			var quadrant = 0 if x < 4 and y < 4 else 255
			rounded += int(_pixel(atlas, 0, 2, 2, 2, x, y) != quadrant)
	check(rounded > 0 and rounded < 32, "a single sand corner has a rounded native-pixel silhouette instead of a square block")
	var field = PackedByteArray()
	field.resize(34 * 34 * 4)
	for index in range(34 * 34):
		field[index * 4] = roundi(sqrt(11.8 / 128.0) * 255.0)
		field[index * 4 + 1] = 255
	var patches = false
	var started = Time.get_ticks_usec()
	for coords in [Vector2i.ZERO, Vector2i(-1, -1), Vector2i(31249990, -31249990)]:
		var first = SeabedTiles.build(field, coords, 1827)
		var right = SeabedTiles.build(field, coords + Vector2i.RIGHT, 1827)
		var down = SeabedTiles.build(field, coords + Vector2i.DOWN, 1827)
		check(first.size() == 1089, "seabed keys use a fixed 1089-byte chunk field")
		var seam = true
		for index in range(33):
			seam = seam and first[index * 33 + 32] == right[index * 33]
			seam = seam and first[32 * 33 + index] == down[index]
		check(seam, "tile keys agree across both chunk seams at signed and distant coordinates")
		check(first == SeabedTiles.build(field, coords, 1827), "worker rebuilds cannot change the seabed")
		patches = patches or first != SeabedTiles.build(field, coords, 5517)
	check(patches, "the seed produces coherent material patches near depth thresholds")
	print("SEABED_RESULT: ", "PASS" if failures == 0 else "FAIL", "; 15 fields_ms=", (Time.get_ticks_usec() - started) / 1000.0)
	quit(0 if failures == 0 else 1)

func _pixel(atlas: Image, a: int, b: int, c: int, d: int, x: int, y: int) -> int:
	var id = SeabedTiles.key(a, b, c, d)
	return roundi(atlas.get_pixel(id % 9 * 8 + x, id / 9 * 8 + y).r * 255.0)
