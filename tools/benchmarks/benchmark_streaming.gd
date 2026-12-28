extends SceneTree

# Headless CPU benchmark: native water, complete mesh assembly and foliage.
# Optional second argument is a previously captured water field baseline.

func _initialize() -> void:
	var visuals = TileVisuals.new()
	var kernel = TerrainKernel.new()
	var timings = {}
	var fields = []
	for kind in ["ocean", "land", "coast", "pond"]:
		var world = WorldData.new(96, 12345)
		world.notifications_enabled = false
		for cy in range(3):
			for cx in range(3):
				var chunk = WorldChunkData.new()
				chunk.elevation.resize(1024)
				for y in range(32):
					for x in range(32):
						var px = cx * 32 + x
						var py = cy * 32 + y
						var wet = kind == "ocean" or (kind == "coast" and px < 48 + roundi(sin(py * 0.2) * 5.0)) or (kind == "pond" and Vector2(px - 47, py - 47).length() < 21.0)
						var index = y * 32 + x
						chunk.terrain[index] = WorldTypes.Tile.WATER if wet else (WorldTypes.Tile.SAND if px % 17 < 3 else WorldTypes.Tile.LAND)
						chunk.elevation[index] = -(1.0 + absf(px - 48) * 0.8) if wet else (0.2 if px % 17 < 3 else 4.0)
						chunk.water_bodies[index] = int(kind == "pond" and wet)
						if not wet and (px + py * 3) % 11 == 0:
							chunk.objects[Vector3i(x, y, WorldTypes.Layer.PLANT)] = WorldTypes.Tile.TREE
						if not wet and (px + py * 7) % 19 == 0:
							chunk.objects[Vector3i(x, y, WorldTypes.Layer.PLANT)] = WorldTypes.Tile.BUSH
				world.chunks[Vector2i(cx, cy)] = chunk
		var snapshot = world.capture_region(Vector2i.ONE)
		var water_us = 0
		var mesh_us = 0
		var foliage_us = 0
		var contact_us = 0
		for index in range(4):
			var started = Time.get_ticks_usec()
			var water = WaterSurfaceBuilder.build(snapshot, Vector2i.ONE, kernel)
			water_us += Time.get_ticks_usec() - started
			if index == 0:
				fields.append({"world": world.snapshot(), "surface": water.surface, "coast": water.coast, "profiles": water.profiles, "seabed": water.seabed})
			var job = ChunkMeshJob.new()
			job.coords = Vector2i.ONE
			job.snapshot = snapshot
			job.visuals = visuals
			started = Time.get_ticks_usec()
			job.build()
			mesh_us += Time.get_ticks_usec() - started
			started = Time.get_ticks_usec()
			FoliageChunkBuilder.build(job.cells, job.coords, visuals, 12345, job.water.profiles)
			foliage_us += Time.get_ticks_usec() - started
			started = Time.get_ticks_usec()
			ContactOcclusion.build(snapshot, Vector2i.ONE, visuals)
			contact_us += Time.get_ticks_usec() - started
			started = Time.get_ticks_usec()
		timings[kind] = {"water_us": water_us / 4.0, "mesh_us": mesh_us / 4.0, "foliage_us": foliage_us / 4.0,
			"contact_us": contact_us / 4.0}
	var args = OS.get_cmdline_user_args()
	if args.size() > 1:
		var previous = FileAccess.open(args[1], FileAccess.READ).get_var()
		for index in range(fields.size()):
			for key in ["surface", "coast"]:
				for pixel in range(fields[index][key].size() / 4):
					var unused = 3 if key == "surface" else 2
					previous[index][key][pixel * 4 + unused] = 0
				assert(fields[index][key] == previous[index][key], "native water pixels differ: %d %s" % [index, key])
			assert(fields[index].profiles == previous[index].profiles, "native bank classification differs")
			assert(fields[index].seabed == previous[index].seabed, "native seabed materials differ")
		print("WATER_BASELINE_PIXELS: PASS")
	print(JSON.stringify(timings))
	var path = args[0] if not args.is_empty() else "res://builds/streaming-benchmark.json"
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(timings, "\t"))
	quit()
