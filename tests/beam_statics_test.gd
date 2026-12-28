extends SceneTree
var failures = 0

func _initialize() -> void:
	var length = 6.0
	var rigidity = 8e9*.12*pow(.25,3)/12
	var weight = 600.0
	var simple = BeamStatics.solve(PackedFloat64Array([length]),PackedFloat64Array([rigidity]),PackedFloat64Array([weight]),PackedInt32Array([0,1]))
	check(simple.stable,"two bearing supports prevent rigid-body motion")
	if simple.stable:
		near(simple.reactions[0],weight*length/2,"simply supported reaction")
		near(simple.moments[0],weight*length*length/8,"uniform load bending moment")
		near(simple.max_sag,5*weight*pow(length,4)/(384*rigidity),"uniform load midspan deflection")
		check(simple.force_error < 1e-6 and simple.moment_error < 1e-6,"force and moment equilibrium")
	var cantilever = BeamStatics.solve(PackedFloat64Array([length]),PackedFloat64Array([rigidity]),PackedFloat64Array([weight]),PackedInt32Array([0]),PackedFloat64Array(),true)
	check(cantilever.stable,"a genuine fixed end supports a cantilever")
	if cantilever.stable:
		near(cantilever.max_sag,weight*pow(length,4)/(8*rigidity),"cantilever tip deflection")
		near(cantilever.moments[0],weight*length*length/2,"cantilever bearing moment")
		check(cantilever.force_error < 1e-6 and cantilever.moment_error < 1e-6,"cantilever equilibrium includes the fixed-end moment")
	var point = BeamStatics.solve(PackedFloat64Array([3,3]),PackedFloat64Array([rigidity,rigidity]),PackedFloat64Array([0,0]),PackedInt32Array([0,2]),PackedFloat64Array([0,2000,0]))
	check(point.stable,"a point load transfers to its bearings")
	if point.stable:
		near(point.max_sag,2000*pow(length,3)/(48*rigidity),"point-load deflection")
		near(Array(point.moments).max(),2000*length/4,"point-load maximum bending moment")
	var weak = BeamStatics.solve(PackedFloat64Array([length]),PackedFloat64Array([rigidity*.5]),PackedFloat64Array([weight]),PackedInt32Array([0,1]))
	near(weak.max_sag,simple.max_sag*2,"lower stiffness increases sag without changing the applied weight")
	var subdivided = BeamStatics.solve(PackedFloat64Array([2,2,2]),PackedFloat64Array([rigidity,rigidity,rigidity]),PackedFloat64Array([weight,weight,weight]),PackedInt32Array([0,3]))
	near(subdivided.max_sag,simple.max_sag,"subdivision preserves the analytic solution")
	var uplift = BeamStatics.solve(PackedFloat64Array([1,2]),PackedFloat64Array([rigidity,rigidity]),PackedFloat64Array([0,0]),PackedInt32Array([0,1]),PackedFloat64Array([0,0,1000]))
	check(uplift.stable and uplift.reactions[0] < 0,"overturning is reported as bearing uplift, not an invented anchor")
	check(not BeamStatics.solve(PackedFloat64Array([length]),PackedFloat64Array([rigidity]),PackedFloat64Array([weight]),PackedInt32Array()).stable,"a floating member is rejected")
	check(not BeamStatics.solve(PackedFloat64Array([length]),PackedFloat64Array([rigidity]),PackedFloat64Array([weight]),PackedInt32Array([0])).stable,"one pinned contact cannot resist a free rotation")
	print("BEAM_STATICS_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(int(failures > 0))

func check(value: bool,message: String) -> void:
	if not value:
		failures += 1
		push_error("BEAM_STATICS: "+message)

func near(value: float,expected: float,message: String) -> void:
	check(absf(value-expected) <= maxf(1e-8,absf(expected)*1e-6),message+": "+str(value)+" vs "+str(expected))
