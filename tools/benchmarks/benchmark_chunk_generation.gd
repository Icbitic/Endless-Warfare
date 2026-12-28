extends SceneTree

# A real first chunk from a fresh process, then a local 5x5 working set.
# Discovery is measured separately from the first decorated terrain slice.
func _initialize() -> void:
	var args = OS.get_cmdline_user_args()
	var seed_value = int(args[0]) if not args.is_empty() else 12345
	var profile = TerrainGenerationProfile.new()
	var content = ContentCatalog.built_in()
	var started = Time.get_ticks_usec()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value, profile)
	var discovery_us = Time.get_ticks_usec() - started
	var coords = WorldData.chunk_at(arch.islands[0].center)
	started = Time.get_ticks_usec()
	var first = OceanTerrain.generate_chunk(coords, seed_value, profile, content)
	var cold_us = Time.get_ticks_usec() - started
	var samples: Array[int] = []
	for y in range(-2, 3):
		for x in range(-2, 3):
			started = Time.get_ticks_usec()
			OceanTerrain.generate_chunk(coords + Vector2i(x, y), seed_value, profile, content)
			samples.append(Time.get_ticks_usec() - started)
	var warm_total = 0
	for value in samples: warm_total += value
	samples.sort()
	var result = {"seed": seed_value, "generator": TerrainGenerationProfile.VERSION, "discovery_ms": discovery_us / 1000.0,
		"first_chunk_ms": cold_us / 1000.0, "working_set_chunks": samples.size(), "working_set_ms": warm_total / 1000.0,
		"median_chunk_ms": samples[samples.size() / 2] / 1000.0, "max_chunk_ms": samples[-1] / 1000.0,
		"chunk_digest": var_to_bytes([first.terrain, first.elevation, first.water_bodies, first.objects]).hex_encode().sha256_text(),
		"decoration_cache": OceanTerrain.stats()}
	print(JSON.stringify(result))
	var output = args[1] if args.size() > 1 else "res://builds/chunk-generation-benchmark.json"
	FileAccess.open(output, FileAccess.WRITE).store_string(JSON.stringify(result, "\t"))
	quit()
