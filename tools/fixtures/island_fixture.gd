class_name IslandFixture
extends RefCounted

# Development-only selection of a complete production island. No alternate
# landscape rules or artificial finite-world layout lives in this fixture.
static func create(seed_value: int, settings: TerrainGenerationProfile = null, with_ruins: bool = false) -> Dictionary:
	return _create(seed_value,settings,with_ruins,45.0,0.0,false)

static func create_biome(seed_value: int, latitude: float, longitude: float = 0.0, settings: TerrainGenerationProfile = null, with_ruins: bool = true) -> Dictionary:
	return _create(seed_value,settings,with_ruins,latitude,longitude,true)

# Repeat fixed camera comparisons on the same coast, whether the island
# this seed produces today is a wilderness, camp or trading town.
static func survey(latitude: float = 45.0, longitude: float = 0.0, geographic: bool = false) -> Dictionary:
	return _create(99, null, false, latitude, longitude, geographic, 2)

# A fixed production site for camera comparisons and roof checks.
static func woodland_ruin() -> Dictionary:
	return at_index(1, 10, 45.0, false)

static func at_index(seed_value: int, index: int, latitude: float, geographic: bool = true) -> Dictionary:
	return _create(seed_value, null, false, latitude, 0.0, geographic, index)

static func _create(seed_value: int, settings: TerrainGenerationProfile, with_ruins: bool, latitude: float, longitude: float, geographic: bool, index: int = -1) -> Dictionary:
	var center = WorldGeography.cell_at(longitude,latitude)
	var file = snapshot(seed_value,[str(index),str(center.x),str(center.y),"1" if with_ruins else "0"])
	if not file: return {"error":ERR_CANT_CREATE}
	var data = JSON.parse_string(file.get_buffer(file.get_32()).get_string_from_utf8())
	var size = int(data.size)
	var world = WorldData.new(size,int(data.seed))
	world.climate_seed = seed_value
	world.climate_enabled = geographic
	world.climate_offset = center - Vector2i.ONE*(size/2)
	world.island_survey = file.get_buffer(size*size*4).to_float32_array()
	world.generation_info = {"profile":(settings if settings else TerrainGenerationProfile.new()).snapshot(),
		"version":TerrainGenerationProfile.VERSION, "start":data.start}
	while file.get_position() < file.get_length():
		var coords = Vector2i(file.get_32(),file.get_32())
		# Finite art-review scenes carry a separate, complete water survey.
		# Preserve their land-only relief and local decoration seed.
		var chunk = ChunkCodec.unpack(file.get_buffer(file.get_32()))
		chunk.landform_height = chunk.elevation
		chunk.elevation = PackedFloat32Array()
		world.chunks[coords] = chunk
	var path = file.get_path_absolute()
	file.close()
	DirAccess.remove_absolute(path)
	for site in data.sites:
		site.bounds = Rect2i(site.pos[0],site.pos[1],site.size[0],site.size[1])
	return {"world":world, "heights":world.island_survey, "error":OK,
		"start":Vector2i(data.start[0],data.start[1]),
		"report":{"ruins":data.sites, "land_cells":int(data.land_cells),"roofs":{"covered_floor_cells":int(data.floors)}},
		"recipe":{"bounds":Rect2i(data.origin[0],data.origin[1],size,size),"seed":int(data.seed),"habitat_origin":world.climate_offset}}

static func snapshot(seed_value: int, args: Array) -> FileAccess:
	var binary = OS.get_environment("EW_FIXTURE_BIN")
	if binary.is_empty():
		binary = ProjectSettings.globalize_path("res://builds/cargo/release/examples/fixture")
		if OS.get_name() == "Windows": binary += ".exe"
	DirAccess.make_dir_recursive_absolute(OS.get_cache_dir())
	var path = OS.get_cache_dir().path_join("ew-fixture-%d-%d.bin" % [OS.get_process_id(),Time.get_ticks_usec()])
	var output = []
	var status = OS.execute(binary,[path,str(seed_value)]+args,output,true)
	if status != OK:
		push_error("Build the offline render fixture with cargo build --release -p ew-terrain --example fixture. Executable %s, status %s %s" % [binary,status,output])
		return null
	return FileAccess.open(path,FileAccess.READ)
