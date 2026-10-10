extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHORE_PROFILE: " + message)

func _run() -> void:
	_check_surveys()
	_check_waterline_drop()
	_check_atlas()
	print("SHORE_PROFILE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _check_surveys() -> void:
	var kernel = TerrainKernel.new()
	for material in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND]:
		for steep in [false, true]:
			var world = WorldData.new(64, 42)
			for cy in range(2):
				for cx in range(2):
					var chunk = WorldChunkData.new()
					chunk.elevation.resize(1024)
					for y in range(32):
						for x in range(32):
							var px = cx * 32 + x
							var index = y * 32 + x
							chunk.terrain[index] = material if px < 32 else WorldTypes.Tile.WATER
							chunk.elevation[index] = (31.5 - px) * (4.0 if steep else 0.3)
					world.chunks[Vector2i(cx, cy)] = chunk
			var before = world.snapshot()
			var first = WaterSurfaceBuilder.build(world.capture_region(Vector2i.ZERO), Vector2i.ZERO, kernel)
			var second = WaterSurfaceBuilder.build(world.capture_region(Vector2i(0, 1)), Vector2i(0, 1), kernel)
			var expected = ShoreProfile.Edge.STEEP if steep and material != WorldTypes.Tile.SAND else ShoreProfile.Edge.GENTLE
			check(first.profiles[17 * 34 + 32] == expected, "grass/mud follow the bank slope; sand stays gentle (%d)" % material)
			for x in range(34):
				check(first.profiles[32 * 34 + x] == second.profiles[x], "north/south profile border is independent of chunk residency")
				check(first.profiles[33 * 34 + x] == second.profiles[34 + x], "shared profile halo agrees across a chunk seam")
			check(first.surface.size() + first.coast.size() == 9248 and first.profiles.size() == 1156, "profiles have fixed worker memory and add no GPU field")
			check(world.snapshot() == before, "edge planning cannot mutate authoritative terrain")

func _check_waterline_drop() -> void:
	# A gentle grass/mud lip can rise into a hill behind the shore. Rotating
	# that coastline must not change it into a cliff by rounding a survey onto
	# the next inland row. An actual ledge over shallow water stays raised.
	var kernel = TerrainKernel.new()
	for material in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]:
		for outward in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			for ledge in [false, true]:
				var world = WorldData.new(64, 42)
				for cy in range(2):
					for cx in range(2):
						var chunk = WorldChunkData.new()
						chunk.elevation.resize(1024)
						for y in range(32):
							for x in range(32):
								var pos = Vector2i(cx * 32 + x, cy * 32 + y)
								var distance = Vector2(outward).dot(Vector2(pos) - Vector2.ONE * 31.5)
								var index = y * 32 + x
								chunk.terrain[index] = material if distance < 0 else WorldTypes.Tile.WATER
								if distance < 0:
									chunk.elevation[index] = 8.0 if ledge else 1.8 + (-distance - 0.5) * 1.4
								else:
									chunk.elevation[index] = -(0.6 + (distance - 0.5) * 0.3)
						world.chunks[Vector2i(cx, cy)] = chunk
				var point = Vector2i(31, 31) + Vector2i(maxi(0, -outward.x), maxi(0, -outward.y))
				var coords = WorldData.chunk_at(point)
				var local = point - coords * 32 + Vector2i.ONE
				var fields = WaterSurfaceBuilder.build(world.capture_region(coords), coords, kernel)
				var expected = ShoreProfile.Edge.STEEP if ledge else ShoreProfile.Edge.GENTLE
				check(fields.profiles[local.y * 34 + local.x] == expected,
					"waterline drop determines grass/mud banks in every direction (%s, ledge=%s)" % [outward, ledge])

func _check_atlas() -> void:
	var start = Time.get_ticks_msec()
	var visuals = TileVisuals.new()
	var atlas = visuals.texture.get_image()
	var mask = visuals.terrain_surface_mask.get_image()
	var water = visuals.water_color
	check(visuals.texture_size.y <= 4096 and not visuals.animation_regions.is_empty(), "profile atlas retains the animation texture budget")
	var invalid_water = 0
	var wet_water = 0
	var dry_sand = 0
	var wet_meadow = 0
	for a in range(TerrainBlendAtlas.PROFILE_COUNT):
		for b in range(TerrainBlendAtlas.PROFILE_COUNT):
			for c in range(TerrainBlendAtlas.PROFILE_COUNT):
				for d in range(TerrainBlendAtlas.PROFILE_COUNT):
					var types = [a, b, c, d]
					var corners = 0
					for bit in range(4):
						corners |= int(types[bit] != 0) << bit
					var region = visuals.material_region(TerrainBlendAtlas.key(a, b, c, d), Vector2i.ZERO)
					var original = visuals.terrain_region(corners, Vector2i.ZERO)
					for y in range(8):
						for x in range(8):
							var point = Vector2i(region.position) + Vector2i(x, y)
							var sea = atlas.get_pixelv(point) == water
							invalid_water += int(sea != (atlas.get_pixelv(Vector2i(original.position) + Vector2i(x, y)) == water))
							wet_water += int(sea and mask.get_pixelv(point).a > 0.01)
							var surface = mask.get_pixelv(point)
							dry_sand += int(surface.b > 0.5 and surface.a < 0.99)
							wet_meadow += int(surface.r > 0.5 and surface.a > 0.01)
	check(invalid_water == 0 and wet_water == 0, "all 1296 transitions preserve the authored rounded water silhouette without receiver leaks")
	check(dry_sand == 0, "every sand pixel remains gentle even beside a raised grass or mud corner")
	check(wet_meadow == 0, "no meadow pixel can receive wash, including mixed low/raised bank corners")
	var join = visuals.material_region(TerrainBlendAtlas.key(1, 3, 1, 3), Vector2i.ZERO)
	var widths: Array[int] = []
	var quiet = true
	for y in range(8):
		var width = 0
		for x in range(8):
			var sand = mask.get_pixelv(Vector2i(join.position) + Vector2i(x, y)).b > 0.5
			width += int(not sand)
			quiet = quiet and (x >= 2 or not sand) and (x < 6 or sand)
		widths.append(width)
	check(widths.min() == 3 and widths.max() == 5 and quiet, "grass/sand joins have small pixel teeth and solid interiors, with matching wash masks")
	for material in range(1, 3):
		var raised = TerrainBlendAtlas.profiled(material, false)
		var lowered = TerrainBlendAtlas.profiled(material, true)
		var high = visuals.material_region(TerrainBlendAtlas.key(raised, raised, 0, 0), Vector2i.ZERO)
		var low = visuals.material_region(TerrainBlendAtlas.key(lowered, lowered, 0, 0), Vector2i.ZERO)
		var changes = 0
		var receivers = 0
		for y in range(8):
			for x in range(8):
				var a = Vector2i(high.position) + Vector2i(x, y)
				var b = Vector2i(low.position) + Vector2i(x, y)
				changes += int(atlas.get_pixelv(a) != atlas.get_pixelv(b))
				receivers += int(mask.get_pixelv(b).a > 0.01)
				check(mask.get_pixelv(a).a == 0.0, "steep faces and upper ground never become swash receivers")
		check(changes > 0 and receivers > 8, "each material has distinct pixel-drawn gentle and steep banks")
		check(receivers < 32, "low banks expose only a narrow substrate rim, never the entire upper ground")
	check(TerrainBlendAtlas.profiled(3, false) == TerrainBlendAtlas.Surface.SAND, "sand never creates a steep beach variant")
	print("SHORE_ATLAS: size=", visuals.texture_size, "; ms=", Time.get_ticks_msec() - start)
