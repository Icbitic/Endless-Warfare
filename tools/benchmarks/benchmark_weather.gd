extends SceneTree

# Native production rendering only: no WebSocket, image readback or simulation
# server in timed samples. Force one draw per sample with automatic drawing off.
var renderer: WorldRenderer
var view: SubViewport
var output: String
var samples = 180
var seconds = 3.0
var ablation = "none"
var reference_source = ""
var _original_shaders: Dictionary = {}
var _reference_shaders: Dictionary = {}
var results: Array[Dictionary] = []

func _initialize() -> void: call_deferred("run")

func step() -> void:
	await process_frame
	RenderingServer.force_draw(false,1.0/60.0)

func settle() -> bool:
	var deadline = Time.get_ticks_msec()+90000
	while Time.get_ticks_msec() < deadline:
		await step()
		if renderer.is_idle(): return true
	return false

func distribution(values: Array[float]) -> Dictionary:
	values.sort()
	var sum = 0.0
	for value in values: sum += value
	return {"mean":sum/maxi(1,values.size()),"median":values[values.size()/2],
		"p99":values[mini(values.size()-1,ceili(values.size()*0.99)-1)],"max":values[-1]}

func select_shader(material: ShaderMaterial) -> void:
	if material == null: return
	if not _original_shaders.has(material): _original_shaders[material] = material.shader
	var original: Shader = _original_shaders[material]
	var desired = original
	if ablation == "reference":
		var path = reference_source.path_join(original.resource_path.trim_prefix("res://"))
		if FileAccess.file_exists(path):
			if not _reference_shaders.has(original):
				var reference = Shader.new()
				reference.code = FileAccess.get_file_as_string(path)
				_reference_shaders[original] = reference
			desired = _reference_shaders[original]
	if desired == material.shader: return
	var parameters = {}
	for uniform in material.shader.get_shader_uniform_list():
		var value = material.get_shader_parameter(uniform.name)
		if value != null: parameters[uniform.name] = value
	material.shader = desired
	for key in parameters: material.set_shader_parameter(key,parameters[key])

func select_shaders() -> void:
	for entry in renderer._foliage_pass.chunks.values():
		select_shader(entry.terrain_material)
		select_shader(entry.grass_material)
	select_shader(renderer.weather._haze_material)
	select_shader(renderer._overview._material)
	select_shader(renderer._overview._backdrop_material)

func measure(width: int, mode: String) -> void:
	var zoom = float(view.size.x)/(width*8.0)
	var focus = Vector2(177,201) if width < 100 else Vector2(187,210)
	renderer.scale = Vector2.ONE*zoom
	renderer.position = Vector2(view.size)*0.5-focus*8.0*zoom
	renderer.set_weather(mode,0.0)
	if not await settle():
		push_error("Weather benchmark failed to settle: %s/%d" % [mode,width])
		quit(1)
		return
	select_shaders()
	renderer.water_reflections = ablation != "reflections"
	if ablation == "surfaces":
		for entry in renderer._foliage_pass.chunks.values():
			for material in [entry.terrain_material,entry.grass_material]:
				for key in ["weather_rain","weather_snow_cover","weather_ice"]: material.set_shader_parameter(key,0.0)
	elif ablation == "particles":
		renderer.weather.rain.set_amount(0.0)
		renderer.weather.snow.set_amount(0.0)
	for frame in range(60): await step()
	var timings: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var reflection_gpu: Array[float] = []
	var composite_gpu: Array[float] = []
	var started = Time.get_ticks_usec()
	var previous = started
	var native_rid = renderer._foliage_pass.viewport.get_viewport_rid()
	var reflection_rid = renderer._foliage_pass.water_reflection_pass.viewport.get_viewport_rid()
	while timings.size() < samples or Time.get_ticks_usec()-started < seconds*1000000.0:
		await step()
		var now = Time.get_ticks_usec()
		timings.append((now-previous)/1000.0)
		previous = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(native_rid))
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(native_rid))
		reflection_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(reflection_rid))
		composite_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid()))
	var wall = distribution(timings)
	var record = {"weather":mode,"ablation":ablation,"reference_variants":_reference_shaders.size(),"width_cells":width,"samples":timings.size(),"seconds":(previous-started)/1000000.0,
		"frame_ms":wall,"mean_fps":1000.0/wall.mean,"p99_equivalent_fps":1000.0/wall.p99,
		"native_cpu_ms":distribution(cpu),"native_gpu_ms":distribution(gpu) if gpu.max() > 0.0 else null,
		"reflection_gpu_ms":distribution(reflection_gpu) if reflection_gpu.max() > 0.0 else null,"composite_gpu_ms":distribution(composite_gpu) if composite_gpu.max() > 0.0 else null,
		"native_size":renderer._foliage_pass.viewport.size,"reflection_size":renderer._foliage_pass.water_reflection_pass.viewport.size,
		"weather_state":renderer.weather.report(),"renderer_state":renderer.stats(),
		"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"nodes":get_node_count(),"video_memory_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)}
	results.append(record)
	FileAccess.open(output.path_join("timing.json"),FileAccess.WRITE).store_string(JSON.stringify({"backend":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"resolution":[view.size.x,view.size.y],"seed":99,
		"vsync":false,"frame_cap":0,"reference_source":reference_source,"clock":"live","sun":"fixed 0 degrees / 39.8 elevation, dynamic lighting enabled",
		"measurement":"uncapped forced native frames; no browser, server, readback or loading in samples","results":results},"\t")+"\n")
	print("WEATHER_BENCH ",JSON.stringify({"weather":mode,"width":width,"fps":record.mean_fps,"p99_ms":wall.p99,"ablation":ablation,"native_gpu":record.native_gpu_ms.median if record.native_gpu_ms != null else null}))

func run() -> void:
	var args = OS.get_cmdline_user_args()
	output = args[0]
	if args.size() > 1: samples = int(args[1])
	if args.size() > 2: seconds = float(args[2])
	if args.size() > 6: reference_source = args[6]
	var widths = args[3].split(",") if args.size() > 3 else PackedStringArray(["60","200","800"])
	var modes = args[4].split(",") if args.size() > 4 else PackedStringArray(["clear","cloudy","light_rain","rain","snowy","foggy"])
	DirAccess.make_dir_recursive_absolute(output)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.render_loop_enabled = false
	view = SubViewport.new()
	view.size = Vector2i(1600,1000)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 768.0
	renderer.cloud_spacing = 128
	renderer.cloud_height = 320.0
	renderer.cloud_speed = 12.0
	renderer.volumetric_lighting = false
	view.add_child(renderer)
	renderer.set_animation_time(-1.0)
	renderer.bind_world(IslandFixture.create(99,null,true).world)
	for target in [view,renderer._foliage_pass.viewport,renderer._foliage_pass.water_reflection_pass.viewport]:
		RenderingServer.viewport_set_measure_render_time(target.get_viewport_rid(),true)
	var treatments = args[5].split(",") if args.size() > 5 else PackedStringArray(["none"])
	for treatment in treatments:
		ablation = treatment
		for width in widths:
			for mode in modes: await measure(int(width),mode)
	print("WEATHER_BENCH_RESULT: PASS")
	quit()
