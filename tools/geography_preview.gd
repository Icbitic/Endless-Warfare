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
		var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, number)
		var size: Vector2i = arch.field_size
		var origin: Vector2i = arch.field_origin
		var environment = WorldEnvironmentSampler.sample(origin, size, number, profile, [arch], WorldEnvironmentSampler.GRID)
		var heights: PackedFloat32Array = environment.heights
		var record = {"seed": number, "family": arch.family, "composition": arch.composition,
			"size": [size.x, size.y], "origin": [origin.x, origin.y], "center": [arch.center.x, arch.center.y],
			"stride": WorldEnvironmentSampler.GRID, "landforms": [], "land_cells": 0, "homes": 0,
			"depths": "geography-%d.bin" % number}
		for entry in environment.landforms:
			var recipe: Dictionary = entry.recipe
			var cells: int = entry.land_cells
			record.land_cells += cells
			record.homes += int(recipe.habitable)
			record.landforms.append({"id": recipe.id, "land_cells": cells,
				"habitable": recipe.habitable, "center": [recipe.center.x, recipe.center.y]})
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
