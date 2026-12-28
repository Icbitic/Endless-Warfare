@abstract
class_name GenerationStage
extends RefCounted

var id: StringName
var after: Array[StringName]

func _init(stage_id: StringName, dependencies: Array[StringName] = []) -> void:
	id = stage_id
	after = dependencies.duplicate()
	after.make_read_only()

@abstract func generate(run: TerrainGenerationRun) -> Variant
