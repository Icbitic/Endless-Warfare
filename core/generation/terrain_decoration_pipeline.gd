class_name TerrainDecorationPipeline
extends RefCounted

# Stable pass order and independent stage seeds; only the supplied worker-owned
# world and context are writable. No generation pass calls a runtime facade.
func generate(world: WorldData, context: TerrainGenerationContext, heights: PackedFloat32Array, timings: Dictionary = {}) -> Dictionary:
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
	var beaches = BeachesPass.new().generate(world, context, heights)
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
	world.notifications_enabled = previous_notifications
	return {"mainland_cells": context.mainland_cells, "land_cells": context.land_cells, "islands": context.islands.duplicate(true),
		"ponds": context.pond_count, "soil": soil, "beaches": beaches, "ruins": context.ruins.duplicate(true), "paths": paths, "farms": farms, "vegetation": vegetation, "timings_ms": timings}

func _materialize(world: WorldData, context: TerrainGenerationContext) -> void:
	var ocean = context.ocean_water()
	for y in range(context.size):
		for x in range(context.size):
			var index = y * context.size + x
			var land = context.land[index] != 0
			if not land and ocean[index] != 0:
				continue
			var coords = Vector2i(x / WorldTypes.CHUNK_SIZE, y / WorldTypes.CHUNK_SIZE)
			if not world.chunks.has(coords):
				world.chunks[coords] = WorldChunkData.new()
			var local_x = x % WorldTypes.CHUNK_SIZE
			var local_y = y % WorldTypes.CHUNK_SIZE
			var local = local_y * WorldTypes.CHUNK_SIZE + local_x
			if land:
				world.chunks[coords].terrain[local] = WorldTypes.Tile.LAND
			else:
				# Classify against the complete island, never a streamed chunk's
				# boundary. A pond crossing storage or host borders stays a pond.
				world.chunks[coords].water_bodies[local] = WorldTypes.WaterBody.POND
