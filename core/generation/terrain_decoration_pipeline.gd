class_name TerrainDecorationPipeline
extends RefCounted

# Add a stage here; its contract owns dependencies, execution and report data.
# The coordinator owns materialization and publication, never stage internals.
const DiscoveriesPass = preload("res://core/generation/discoveries_pass.gd")
const TidelinePass = preload("res://core/generation/tideline_pass.gd")
const RESERVED_STAGE_IDS: Array[StringName] = [&"mainland_cells", &"land_cells", &"islands", &"ponds", &"timings_ms", &"materialize"]
var _plan: GenerationPlan

static func through_sites() -> Array[GenerationStage]:
	return [SoilPass.new(), BeachesPass.new(), RuinsPass.new()]

func _init(stages: Array[GenerationStage] = []) -> void:
	if stages.is_empty():
		stages = through_sites()
		stages.append_array([RuinPathsPass.new(), TidelinePass.new(), VegetationPass.new(),
			RuinRoofsPass.new(), DiscoveriesPass.new()])
	_plan = GenerationPlan.new(stages, RESERVED_STAGE_IDS)

func generate(world: WorldData, context: TerrainGenerationContext, heights: PackedFloat32Array, timings: Dictionary = {}) -> Dictionary:
	if not _plan.validation_error.is_empty():
		push_error(_plan.validation_error)
		return {}
	var profile = context.profile
	# A worker owns a fresh world exclusively. Views receive only its completed
	# replacement; no pass touches scene nodes or textures.
	var previous_notifications = world.notifications_enabled
	world.notifications_enabled = false
	var started = Time.get_ticks_usec()
	_materialize(world, context)
	timings.materialize_ms = (Time.get_ticks_usec() - started) / 1000.0
	var run = TerrainGenerationRun.new(world, context, heights)
	_plan.execute(run, timings)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(), "start": [context.center.x, context.center.y]}
	world.notifications_enabled = previous_notifications
	var report = {"mainland_cells": context.mainland_cells, "land_cells": context.land_cells, "islands": context.islands.duplicate(true),
		"ponds": context.pond_count, "timings_ms": timings}
	report.merge(run.reports)
	return report

func _materialize(world: WorldData, context: TerrainGenerationContext) -> void:
	var fields = TerrainKernel.new().materialize_island(context.size,context.land,context.ocean_water())
	for coords in fields:
		var chunk = WorldChunkData.new()
		chunk.terrain = fields[coords].terrain
		chunk.water_bodies = fields[coords].water_bodies
		world.chunks[coords] = chunk
