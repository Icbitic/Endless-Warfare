extends SceneTree

func _initialize() -> void:
	var state = WorldPresentationState.new()
	assert(state.assign_value("object_sun",Vector3(.3,.8,-.5).normalized()))
	assert(state.assign_value("world_ambient_strength",1))
	assert(state.world_ambient_strength == 1.0 and state.has_value("object_sun"))
	assert(state.assign_value("presentation_origin",Vector2(1,2)))
	assert(not state.accepts_value("invented_uniform",0.5))
	assert(not state.accepts_value("object_sun",Color.WHITE))
	assert(not state.accepts_value("revision",0))
	assert(not state.accepts_value("presentation_origin",[Vector2.ZERO]))
	var view = NativeViewState.new()
	view.bounds = Rect2(-64,-32,128,64)
	view.cell_origin = Vector2i(-100000,200000)
	assert(view.bounds.get_area() == 8192 and view.cell_origin.x == -100000)
	print("PRESENTATION_STATE_RESULT: PASS; typed inputs and native view contract")
	quit()
