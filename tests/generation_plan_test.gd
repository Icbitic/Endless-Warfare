extends SceneTree

var failures = 0

class ProbeStage extends GenerationStage:
	func generate(run: TerrainGenerationRun) -> Dictionary:
		# A real mutation proves invalid plans never begin execution.
		run.world.set_cell(run.reports.size(), 0, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
		return {"predecessors": run.reports.keys()}

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("GENERATION_PLAN: " + message)

func _initialize() -> void:
	var context = TerrainGenerationContext.new(8, 42, TerrainGenerationProfile.new())
	var run = TerrainGenerationRun.new(WorldData.new(8, 42), context)
	var timings = {"geometry_ms": 7.0}
	var plan = GenerationPlan.new([ProbeStage.new(&"third", [&"second"]), ProbeStage.new(&"first"), ProbeStage.new(&"second", [&"first"])])
	check(plan.validation_error.is_empty() and plan.execute(run, timings) == OK, "out-of-order registration resolves dependencies")
	check(run.reports.keys() == [&"first", &"second", &"third"], "reports follow dependency order")
	check(run.reports.third.predecessors == [&"first", &"second"], "stages see only completed reports")
	check(timings.has("first_ms") and timings.has("second_ms") and timings.has("third_ms") and timings.geometry_ms == 7.0, "stage timings are automatic and preserve caller timings")
	var extension = ProbeStage.new(&"extension", [&"third"])
	var extended = GenerationPlan.new([extension, ProbeStage.new(&"first"), ProbeStage.new(&"third", [&"second"]), ProbeStage.new(&"second", [&"first"])])
	check(extended.execute(run, {}) == OK and run.reports.has(&"extension"), "an additional stage publishes without coordinator changes")
	var independent = GenerationPlan.new([ProbeStage.new(&"z"), ProbeStage.new(&"a")])
	check(independent.execute(run, {}) == OK and run.reports.keys() == [&"z", &"a"], "independent stages retain registration order")
	var snapshot = run.world.snapshot()
	var reports = run.reports.duplicate(true)
	for invalid in [
		GenerationPlan.new([null]),
		GenerationPlan.new([ProbeStage.new(&"a"), ProbeStage.new(&"a")]),
		GenerationPlan.new([ProbeStage.new(&"a", [&"missing"]) ]),
		GenerationPlan.new([ProbeStage.new(&"a", [&"b"]), ProbeStage.new(&"b", [&"a"])]),
		GenerationPlan.new([ProbeStage.new(&"a", [&"a"])]),
		GenerationPlan.new([ProbeStage.new(&"")]),
		GenerationPlan.new([ProbeStage.new(&"land_cells")], TerrainDecorationPipeline.RESERVED_STAGE_IDS),
		GenerationPlan.new([ProbeStage.new(&"materialize")], TerrainDecorationPipeline.RESERVED_STAGE_IDS),
	]:
		check(not invalid.validation_error.is_empty() and invalid.execute(run, {}) == ERR_INVALID_PARAMETER, "invalid plan rejected before execution")
		check(run.world.snapshot() == snapshot and run.reports == reports, "invalid plan preserves terrain and prior reports")
	print("GENERATION_PLAN_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
