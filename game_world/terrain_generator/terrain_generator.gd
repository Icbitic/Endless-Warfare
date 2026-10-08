class_name TerrainGenerator
extends RefCounted

var report: Dictionary = {}

func generate_streamed(world: WorldData, settings: TerrainGenerationProfile) -> Error:
	if not world or not world.chunks.is_empty() or (not world.is_ocean() and world.map_size < ProceduralTerrain.MIN_WORLD_SIZE):
		return ERR_INVALID_PARAMETER
	var profile = settings.copy()
	if profile == null:
		return ERR_INVALID_PARAMETER
	var start: Vector2i
	if world.is_ocean():
		var arch = OceanAtlas.archipelago(Vector2i.ZERO, world.world_seed, profile.ocean_density, profile.ocean_island_scale, profile.ocean_cluster_layout)
		start = arch.islands[0].center
	else:
		start = OceanLayoutPlan.create(world.map_size, world.world_seed, profile).start
	var region = ProceduralTerrain.region_at(start)
	var initial = ProceduralTerrain.generate_region(region, world.map_size, world.world_seed, profile, world.content)
	if initial.error != OK:
		return initial.error
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(),
		"start": [start.x, start.y], "streaming": ProceduralTerrain.descriptor(world.content, world.is_ocean())}
	world.install_region(region, initial)
	return OK

func generate(world: WorldData, settings: TerrainGenerationProfile = null) -> Error:
	report.clear()
	if not world or not world.chunks.is_empty():
		return ERR_ALREADY_IN_USE
	if world.map_size < 16 or world.world_seed < 0 or world.world_seed > 2147483647:
		return ERR_INVALID_PARAMETER
	var profile = settings.copy() if settings else TerrainGenerationProfile.new()
	if profile == null:
		return ERR_INVALID_PARAMETER
	var context = TerrainGenerationContext.new(world, profile)
	var timings = {}
	var started = Time.get_ticks_usec()
	LandscapePass.new().generate(context)
	timings.landscape_ms = (Time.get_ticks_usec() - started) / 1000.0
	return _decorate(world, context, timings)

func generate_island_group(world: WorldData, recipe: Dictionary, settings: TerrainGenerationProfile) -> Error:
	# A complete geographic feature may cross several loading regions. Always
	# generate it from its own recipe before slicing, so no seam becomes a coast.
	var context = OceanLayoutPass.group_context(recipe, settings)
	var started = Time.get_ticks_usec()
	LandscapePass.new().complete(context)
	return _decorate(world, context, {"landscape_ms": (Time.get_ticks_usec() - started) / 1000.0})

func _decorate(world: WorldData, context: TerrainGenerationContext, timings: Dictionary) -> Error:
	var started: int
	var profile = context.profile
	# A worker owns a fresh world exclusively. Views receive only its completed
	# replacement; no pass touches scene nodes or textures.
	var previous_notifications = world.notifications_enabled
	world.notifications_enabled = false
	started = Time.get_ticks_usec()
	_materialize(world, context)
	timings.materialize_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var soil = SoilPass.new().generate(world, context)
	timings.soil_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var beaches = BeachesPass.new().generate(world, context)
	soil.mud_cells -= beaches.replaced_mud_cells
	timings.beaches_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	RuinsPass.new().generate(world, context)
	timings.ruins_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var paths = RuinPathsPass.new().generate(world, context)
	timings.paths_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var farms = FarmsPass.new().generate(world, context)
	timings.farms_ms = (Time.get_ticks_usec() - started) / 1000.0
	started = Time.get_ticks_usec()
	var vegetation = VegetationPass.new().generate(world, context)
	timings.vegetation_ms = (Time.get_ticks_usec() - started) / 1000.0
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(), "start": [context.center.x, context.center.y]}
	if not context.archipelago_sites.is_empty():
		world.generation_info.geography = OceanGeography.from_context(context)
	world.notifications_enabled = previous_notifications
	report = {"mainland_cells": context.mainland_cells, "land_cells": context.land_cells, "islands": context.islands.duplicate(true), "coast_islands": maxi(1, context.island_sites.size()),
		"rivers": context.river_count, "ponds": context.pond_count, "soil": soil, "beaches": beaches, "ruins": context.ruins.duplicate(true), "paths": paths, "farms": farms, "vegetation": vegetation, "timings_ms": timings,
		"geography": world.generation_info.get("geography", {})}
	return OK

func _materialize(world: WorldData, context: TerrainGenerationContext) -> void:
	for y in range(context.size):
		for x in range(context.size):
			if context.land[y * context.size + x] == 0:
				continue
			var coords = Vector2i(x / WorldTypes.CHUNK_SIZE, y / WorldTypes.CHUNK_SIZE)
			if not world.chunks.has(coords):
				world.chunks[coords] = WorldChunkData.new()
			var local_x = x % WorldTypes.CHUNK_SIZE
			var local_y = y % WorldTypes.CHUNK_SIZE
			world.chunks[coords].terrain[local_y * WorldTypes.CHUNK_SIZE + local_x] = WorldTypes.Tile.LAND
