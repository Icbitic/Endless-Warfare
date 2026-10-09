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
		var arch = OceanAtlas.archipelago(Vector2i.ZERO, world.world_seed, profile.ocean_density, profile.ocean_island_scale)
		start = arch.islands[0].center
	else:
		start = OceanLayoutPlan.create(world.map_size, world.world_seed, profile).start
	var region = ProceduralTerrain.region_at(start)
	var initial = ProceduralTerrain.generate_region(region, world.map_size, world.world_seed, profile, world.content)
	if initial.error != OK:
		return initial.error
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(),
		"start": [start.x, start.y], "streaming": ProceduralTerrain.descriptor(world.content)}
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
	var context = TerrainGenerationContext.new(world.map_size, world.world_seed, profile)
	var timings = {}
	var started = Time.get_ticks_usec()
	LandscapePass.new().generate(context)
	timings.landscape_ms = (Time.get_ticks_usec() - started) / 1000.0
	report = TerrainDecorationPipeline.new().generate(world, context, timings)
	return OK

func generate_island_group(world: WorldData, recipe: Dictionary, settings: TerrainGenerationProfile) -> Error:
	# A complete geographic feature may cross several loading regions. Always
	# generate it from its own recipe before slicing, so no seam becomes a coast.
	var context = OceanLayoutPass.group_context(recipe, settings)
	var started = Time.get_ticks_usec()
	LandscapePass.new().complete(context)
	report = TerrainDecorationPipeline.new().generate(world, context, {"landscape_ms": (Time.get_ticks_usec() - started) / 1000.0})
	return OK
