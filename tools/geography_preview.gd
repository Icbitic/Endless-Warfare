extends SceneTree

# Export the finished production geography, including coastal cleanup and
# pools. Python only composes the charts; it does not generate any land.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/geography"
	DirAccess.make_dir_recursive_absolute(directory)
	var seeds = [5, 8, 7, 12345, 22, 42]
	if args.size() > 1:
		seeds = Array(args.slice(1)).map(func(value): return int(value))
	var records = []
	var profile = TerrainGenerationProfile.new()
	for number in seeds:
		var started = Time.get_ticks_msec()
		var arch = OceanAtlas.archipelago(Vector2i.ZERO, number)
		var size: Vector2i = arch.field_size
		var origin: Vector2i = arch.field_origin
		var heights = TerrainKernel.new().seabed_grid(origin, size, number, [arch], OceanElevation.GRID)
		var record = {"seed": number, "family": arch.family, "composition": arch.composition,
			"size": [size.x, size.y], "origin": [origin.x, origin.y], "center": [arch.center.x, arch.center.y],
			"stride": OceanElevation.GRID, "landforms": [], "land_cells": 0, "homes": 0,
			"depths": "geography-%d.bin" % number}
		for recipe in arch.landforms:
			var geometry = IslandGeometry.generate(recipe, number, profile, arch)
			var context: TerrainGenerationContext = geometry.context
			var first = Vector2i(WorldTypes.floor_div(recipe.bounds.position.x - origin.x, 16), WorldTypes.floor_div(recipe.bounds.position.y - origin.y, 16)).max(Vector2i.ZERO)
			var last = Vector2i(ceili((recipe.bounds.end.x - origin.x) / 16.0), ceili((recipe.bounds.end.y - origin.y) / 16.0)).min(size)
			for y in range(first.y, last.y):
				for x in range(first.x, last.x):
					var point = origin + Vector2i(x, y) * 16
					if not recipe.bounds.has_point(point):
						continue
					var owner = OceanAtlas.landform_at(arch, point)
					var local: Vector2i = point - recipe.bounds.position
					var height: float = geometry.heights[local.y * context.size + local.x]
					var index = y * size.x + x
					if owner == recipe.code or height > 0.0:
						heights[index] = height
					elif owner == 0:
						heights[index] = maxf(heights[index], height)
			record.land_cells += context.land_cells
			record.homes += int(recipe.habitable)
			record.landforms.append({"id": recipe.id, "land_cells": context.land_cells,
				"habitable": recipe.habitable, "center": [recipe.center.x, recipe.center.y]})
			if recipe.code % 16 == 0:
				await process_frame
		var output = FileAccess.open(directory.path_join(record.depths), FileAccess.WRITE)
		if output == null:
			quit(1)
			return
		output.store_buffer(heights.to_byte_array())
		output.close()
		record.seconds = (Time.get_ticks_msec() - started) / 1000.0
		records.append(record)
		print("GEOGRAPHY_PREVIEW_ARCH: ", number, "; ", arch.family, "/", arch.composition,
			"; islands=", arch.islands.size(), "; islets=", arch.landforms.size() - arch.islands.size(), "; land=", record.land_cells, "; seconds=", record.seconds)
	var manifest = FileAccess.open(directory.path_join("geography.json"), FileAccess.WRITE)
	manifest.store_string(JSON.stringify({"generator": TerrainGenerationProfile.VERSION,
		"source": "finished IslandGeometry and streamed water composition", "archipelagos": records}, "\t"))
	manifest.close()
	print("GEOGRAPHY_PREVIEW_RESULT: PASS")
	quit(0)
