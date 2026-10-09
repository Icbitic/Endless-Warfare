extends SceneTree

# One reproducible terrain/domain workload. Fresh process = cold caches.
# Checksums distinguish performance changes from changes to world geometry.

func digest(value: Variant) -> String:
	return var_to_bytes(value).hex_encode().sha256_text()

func _initialize():
	var args = OS.get_cmdline_user_args()
	var seed_value = int(args[0]) if not args.is_empty() else 12345
	var profile = TerrainGenerationProfile.new()
	var started = Time.get_ticks_usec()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value)
	var arch_ms = (Time.get_ticks_usec() - started) / 1000.0
	var recipe = arch.islands[0]
	started = Time.get_ticks_usec()
	var geometry = IslandGeometry.generate(recipe, seed_value, profile, arch)
	var cold_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	for _index in range(4):
		IslandGeometry.generate(recipe, seed_value, profile, arch)
	var repeated_ms = (Time.get_ticks_usec() - started) / 1000.0
	var region = ProceduralTerrain.region_at(recipe.center)
	started = Time.get_ticks_usec()
	var terrain = OceanTerrain.generate_region(region, seed_value, profile, ContentCatalog.built_in())
	var region_ms = (Time.get_ticks_usec() - started) / 1000.0
	var chunks = []
	var coords = terrain.chunks.keys()
	coords.sort()
	for point in coords:
		var chunk = terrain.chunks[point]
		chunks.append([chunk.snapshot(point), chunk.elevation])
	started = Time.get_ticks_usec()
	var partition = DomainPartition.create(arch, seed_value, profile)
	var partition_ms = (Time.get_ticks_usec() - started) / 1000.0
	var result = {"seed": seed_value, "generator": TerrainGenerationProfile.VERSION, "arch": digest([arch.elevation, arch.field_features, arch.chunk_domains, arch.landforms]),
		"geometry": digest([geometry.heights, geometry.context.land]), "region": digest(chunks),
		"partition": digest([partition.bounds, partition.owners]),
		"arch_ms": arch_ms, "cold_geometry_ms": cold_ms, "four_repeated_geometry_ms": repeated_ms,
		"region_ms": region_ms, "partition_ms": partition_ms,
		"region_cache": WorldRegions.stats(), "geometry_cache": IslandGeometry.stats(), "decoration_cache": OceanTerrain.stats()}
	print(JSON.stringify(result))
	var path = args[1] if args.size() > 1 else "res://builds/generation-benchmark.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var output = FileAccess.open(path, FileAccess.WRITE)
	if output == null:
		quit(1)
		return
	output.store_string(JSON.stringify(result, "\t"))
	quit()
