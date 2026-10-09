extends SceneTree

func _initialize():
	# Random rectangular fixtures verify native smoothing against the direct
	# eight-neighbor specification, including scan-order and boundary behavior.
	var rng = RandomNumberGenerator.new()
	rng.seed = 34213
	var kernel = TerrainKernel.new()
	for _case in range(100):
		var size = Vector2i(rng.randi_range(1, 48), rng.randi_range(1, 48))
		var source = PackedByteArray()
		source.resize(size.x * size.y)
		for i in range(source.size()):
			source[i] = rng.randi_range(0, 1)
		var expected = source.duplicate()
		for y in range(1, size.y - 1):
			for x in range(1, size.x - 1):
				var neighbors = 0
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						if dx != 0 or dy != 0:
							neighbors += source[(y + dy) * size.x + x + dx]
				if neighbors <= 2:
					expected[y * size.x + x] = 0
				elif neighbors >= 6:
					expected[y * size.x + x] = 1
		assert(kernel.smooth_land(size, source) == expected)
	print("GENERATION_PROPERTY_RESULT: PASS")
	quit()
