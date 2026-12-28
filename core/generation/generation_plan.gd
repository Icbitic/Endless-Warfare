class_name GenerationPlan
extends RefCounted

# Resolve and validate dependencies once, before any stage mutates a world.
# Registration order breaks ties so independent stages remain deterministic.
var validation_error: String = ""
var _ordered: Array[GenerationStage] = []

func _init(stages: Array[GenerationStage], reserved_ids: Array[StringName] = []) -> void:
	var pending: Array[GenerationStage] = stages.duplicate()
	var registered: Dictionary = {}
	for stage in pending:
		if stage == null or stage.id.is_empty() or registered.has(stage.id) or stage.id in reserved_ids:
			validation_error = "Null, empty, duplicate or reserved generation stage ID"
			return
		registered[stage.id] = true
	for stage in pending:
		for dependency in stage.after:
			if not registered.has(dependency):
				validation_error = "Missing dependency %s for stage %s" % [dependency, stage.id]
				return
	var completed: Dictionary = {}
	while not pending.is_empty():
		var ready = -1
		for index in range(pending.size()):
			if pending[index].after.all(func(dependency): return completed.has(dependency)):
				ready = index
				break
		if ready < 0:
			validation_error = "Cyclic generation stage dependencies"
			_ordered.clear()
			return
		var stage = pending[ready]
		_ordered.append(stage)
		completed[stage.id] = true
		pending.remove_at(ready)
	_ordered.make_read_only()

func execute(run: TerrainGenerationRun, timings: Dictionary) -> Error:
	if not validation_error.is_empty():
		return ERR_INVALID_PARAMETER
	run.reports.clear()
	for stage in _ordered:
		var started = Time.get_ticks_usec()
		run.reports[stage.id] = stage.generate(run)
		timings[String(stage.id) + "_ms"] = (Time.get_ticks_usec() - started) / 1000.0
	return OK
