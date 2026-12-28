extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHORE_PROFILE: " + message)

func _run() -> void:
	_check_batched_profiles()
	_check_surveys()
	_check_waterline_drop()
	_check_atlas()
	print("SHORE_PROFILE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _check_batched_profiles() -> void:
	# A winding shoreline crosses two borders and includes oblique surveys.
	var kernel = TerrainKernel.new()
	var land = PackedByteArray()
	var heights = PackedFloat32Array()
	var coast = PackedInt32Array()
	for y in 48:
		var bank = 21 + roundi(sin(y * 0.25) * 7)
		for x in 48:
			land.append(int(x <= bank))
			heights.append((bank + 0.5 - x) * (0.2 + y * 0.05))
			if x == bank:
				coast.append(y * 48 + x)
	var surveys = kernel.shore_surveys(48, land, heights, coast)
	check(surveys.size() == coast.size(), "batch keeps shore order and count")
	for i in surveys.size():
		var normal = ShoreProfile.outward(land, 48, coast[i])
		var expected = ShoreProfile.survey(land, heights, PackedByteArray(), 48, coast[i], normal, 1.0)
		check(surveys[i] == expected, "batched profile agrees at shoreline row %d" % i)
	check(kernel.shore_surveys(48, land, heights, PackedInt32Array([-1])).is_empty(), "negative shore index rejected")
	check(kernel.shore_surveys(47, land, heights, coast).is_empty(), "mismatched elevation grid rejected")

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
	var lip_layers = {}
	var invalid_lips = 0
	var bank_faces = 0
	var invalid_faces = 0
	var invalid_codes = 0
	var rim_layers = {}
	var invalid_rims = 0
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
					for y in range(WorldTypes.CELL_PIXELS):
						for x in range(WorldTypes.CELL_PIXELS):
							var point = Vector2i(region.position) + Vector2i(x, y)
							var sea = atlas.get_pixelv(point) == water
							invalid_water += int(sea != (atlas.get_pixelv(Vector2i(original.position) + Vector2i(x, y)) == water))
							wet_water += int(sea and mask.get_pixelv(point).a > 0.01)
							var surface = mask.get_pixelv(point)
							var code = roundi(surface.a * 255.0)
							invalid_codes += int(code not in [0,1,85,170,255])
							if code == 85 or code == 170:
								var inset = roundi(surface.g * 255.0)
								invalid_rims += int(inset < 4 or inset > 16 or surface.b > 0.25)
								rim_layers[inset] = true
							if code == 1:
								bank_faces += 1
								invalid_faces += int(sea or surface.r > 0.5 or surface.b > 0.5)
							if surface.b > 0.001 and surface.b < 0.25:
								var level = roundi(surface.b * 255.0)
								lip_layers[level] = true
								invalid_lips += int(sea or code != 0 or (surface.r < 0.5 and surface.g < 0.1))
							dry_sand += int(surface.b > 0.5 and surface.a < 0.99)
							wet_meadow += int(surface.r > 0.5 and surface.a > 0.01)
	check(invalid_water == 0 and wet_water == 0, "all 1296 transitions preserve the authored rounded water silhouette without receiver leaks")
	check(dry_sand == 0, "every sand pixel remains gentle even beside a raised grass or mud corner")
	check(wet_meadow == 0, "no meadow pixel can receive wash, including mixed low/raised bank corners")
	check(invalid_lips == 0 and lip_layers.size() == 3 and [16, 32, 48].all(func(n): return lip_layers.has(n)),
		"all three bank lip steps stay on dry meadow or mud above the exposed face")
	check(bank_faces > 100 and invalid_faces == 0 and invalid_codes == 0,
		"reserved bank orientation marks only exposed earth faces and preserves the existing swash codes")
	check(invalid_rims == 0 and [4,8,12,16].all(func(s): return rim_layers.has(s)),
		"low earth and mud follow the painted bank up to a dry inner step")
	_check_painted_joins(visuals, mask)
	for material in range(1, 3):
		var raised = TerrainBlendAtlas.profiled(material, false)
		var lowered = TerrainBlendAtlas.profiled(material, true)
		var high = visuals.material_region(TerrainBlendAtlas.key(raised, raised, 0, 0), Vector2i.ZERO)
		var low = visuals.material_region(TerrainBlendAtlas.key(lowered, lowered, 0, 0), Vector2i.ZERO)
		var changes = 0
		var receivers = 0
		for y in range(WorldTypes.CELL_PIXELS):
			for x in range(WorldTypes.CELL_PIXELS):
				var a = Vector2i(high.position) + Vector2i(x, y)
				var b = Vector2i(low.position) + Vector2i(x, y)
				changes += int(atlas.get_pixelv(a) != atlas.get_pixelv(b))
				receivers += int(mask.get_pixelv(b).a > 0.01)
				# One reserved byte marks a vertical face; the swash receiver
				# still decodes to zero exactly, as in the production shader.
				check(roundi(mask.get_pixelv(a).a * 3.0) == 0, "steep faces and upper ground never become swash receivers")
		check(changes > 0 and receivers > 32, "each material has distinct pixel-drawn gentle and steep banks")
		check(receivers < 128, "low banks expose only a narrow substrate rim, never the entire upper ground")
	check(TerrainBlendAtlas.profiled(3, false) == TerrainBlendAtlas.Surface.SAND, "sand never creates a steep beach variant")
	print("SHORE_ATLAS: size=", visuals.texture_size, "; ms=", Time.get_ticks_msec() - start)

func _check_painted_joins(visuals: TileVisuals, surface: Image) -> void:
	# Check the rendered material footprints. A shared border may be jagged,
	# but sand joins must not contain detached grass/mud flecks or pinholes.
	var compared = 0
	var disconnected = 0
	var wrong_corners = 0
	var invented_grass = 0
	for a in range(1, 4):
		for b in range(1, 4):
			for c in range(1, 4):
				for d in range(1, 4):
					var materials = [a, b, c, d]
					if TerrainBlendAtlas.Surface.SAND not in materials:
						continue # Original mud/grass art is checked byte-for-byte separately.
					var options: Array = visuals._terrain_blend_lookup[TerrainBlendAtlas.key(a, b, c, d)]
					for region: Rect2 in options:
						var pixels: Array[int] = []
						for y in range(WorldTypes.CELL_PIXELS):
							for x in range(WorldTypes.CELL_PIXELS):
								var mask = surface.get_pixelv(Vector2i(region.position) + Vector2i(x, y))
								pixels.append(3 if mask.b > 0.5 else (1 if mask.r > 0.5 else 2))
						for bit in range(4):
							wrong_corners += int(pixels[[0, 15, 240, 255][bit]] != materials[bit])
						var reached: Array[Vector2i] = [Vector2i(0, 0), Vector2i(15, 0), Vector2i(0, 15), Vector2i(15, 15)]
						var head = 0
						while head < reached.size():
							var point = reached[head]
							head += 1
							for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
								var neighbor = point + offset
								if Rect2i(0, 0, 16, 16).has_point(neighbor) and neighbor not in reached and pixels[neighbor.y * 16 + neighbor.x] == pixels[point.y * 16 + point.x]:
									reached.append(neighbor)
						disconnected += 256 - reached.size()
						compared += 256
						if TerrainBlendAtlas.Surface.GRASS not in materials:
							invented_grass += pixels.count(TerrainBlendAtlas.Surface.GRASS)
	check(disconnected == 0 and wrong_corners == 0 and compared > 32000, "every sand/grass/mud join keeps each material connected to its own corner, without detached flecks or holes")
	check(invented_grass == 0, "sand/mud joins never invent grass flecks")
	var jagged = 0
	for region: Rect2 in visuals._terrain_blend_lookup[TerrainBlendAtlas.key(3, 3, 1, 1)]:
		var depths: Array[int] = []
		for x in range(WorldTypes.CELL_PIXELS):
			var depth = 0
			for y in range(WorldTypes.CELL_PIXELS):
				depth += int(surface.get_pixelv(Vector2i(region.position) + Vector2i(x, y)).b > 0.5)
			depths.append(depth)
		jagged += int(depths.min() != depths.max())
	check(jagged > 0, "cleaning decorative flecks retains irregular pixel-drawn borders")
	print("PAINTED_JOINS: compared=", compared, "; disconnected=", disconnected, "; wrong_corners=", wrong_corners, "; invented_grass=", invented_grass)
