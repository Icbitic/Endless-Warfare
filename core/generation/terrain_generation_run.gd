class_name TerrainGenerationRun
extends RefCounted

# One worker owns this run and its scratch context. Stages cannot reach a live
# session, renderer or server; their inputs and published reports are explicit.
var world: WorldData
var context: TerrainGenerationContext
var heights: PackedFloat32Array
var reports: Dictionary = {}

func _init(target: WorldData, scratch: TerrainGenerationContext, depth: PackedFloat32Array = PackedFloat32Array()) -> void:
	world = target
	context = scratch
	heights = depth
