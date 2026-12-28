extends SceneTree

# Follow a repeatable camera path through a dense, wet island. Do not read
# textures or write samples to disk in the measured loop. The default measures
# the live render loop. "forced" steps one offscreen draw per process frame.
const FOCUS = Vector2(252, 200)
var view: SubViewport
var renderer: WorldRenderer
var foliage: FoliageViewport
var forced = false
var frames: Array[Dictionary] = []

func _initialize() -> void:
	call_deferred("_run")

func _frame() -> void:
	await process_frame
	if forced:
		RenderingServer.force_draw(false, 1.0 / 60.0)
	else:
		await RenderingServer.frame_post_draw

func _look_at(width: float, center: Vector2 = FOCUS) -> void:
	var zoom = view.size.x / (width * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - center * WorldTypes.CELL_SIZE * zoom

func _settle(width: float) -> bool:
	_look_at(width)
	var deadline = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline:
		await _frame()
		if renderer.is_idle():
			for i in 45: await _frame()
			return true
	return false

func _sweep(label: String, start: float, finish: float, count: int, pan: float = 0.0) -> void:
	var stride = foliage._art_stride
	var raster = foliage.viewport.size
	var overview = renderer.overview_weight >= 1.0
	var last = Time.get_ticks_usec()
	for i in count:
		var phase = TAU * i / count
		var width = lerpf(start, finish, (1.0 - cos(phase)) * 0.5)
		_look_at(width, FOCUS + Vector2(sin(phase), 0.25 * sin(phase * 2.0)) * pan)
		await _frame()
		var now = Time.get_ticks_usec()
		var wide = renderer.overview_weight >= 1.0
		frames.append({
			"tour": label, "frame": i, "width": width, "ms": (now - last) / 1000.0,
			"renderer_ms": renderer.last_work_usec / 1000.0,
			"stride": foliage._art_stride, "stride_changed": stride != foliage._art_stride,
			"resized": raster != foliage.viewport.size, "overview_changed": overview != wide,
			"overview_weight": renderer.overview_weight
		})
		last = now
		stride = foliage._art_stride
		raster = foliage.viewport.size
		overview = wide

func _summarize() -> Dictionary:
	var groups = {}
	for frame in frames:
		if not groups.has(frame.tour): groups[frame.tour] = []
		groups[frame.tour].append(frame.ms)
	var results = {}
	for label in groups:
		var values: Array = groups[label]
		values.sort()
		var count = values.size()
		var total = values.reduce(func(acc, ms): return acc + ms, 0.0)
		results[label] = {
			"frames": count, "fps": 1000.0 * count / total,
			"p50_ms": values[count / 2], "p95_ms": values[ceili(0.95 * count) - 1],
			"p99_ms": values[ceili(0.99 * count) - 1], "max_ms": values[-1]
		}
		print(label, " ", JSON.stringify(results[label]))
	return results

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or args.is_empty() or (args.size() > 1 and args[1] not in ["live", "forced"]):
		push_error("Use a graphics device and pass -- <output directory> [live|forced]")
		quit(1)
		return
	var directory = ProjectSettings.globalize_path(args[0])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_error("Cannot create " + directory)
		quit(1)
		return
	forced = args.size() > 1 and args[1] == "forced"
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.render_loop_enabled = not forced
	view = SubViewport.new()
	view.size = Vector2i(1280, 800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = preload("res://game_world/rendering/world_renderer.tscn").instantiate()
	view.add_child(renderer)
	foliage = renderer._foliage_pass
	renderer.bind_world(IslandFixture.create_biome(99, 8.0).world)
	renderer.environment.fixed_days = 24.5
	renderer.set_animation_time(-1.0)
	renderer.set_weather("rain", 0)
	if not await _settle(205.0):
		push_error("Rainforest failed to settle")
		quit(1)
		return
	for cycle in 3: await _sweep("crowns", 206.0, 234.0, 124)
	for cycle in 2: await _sweep("map", 88.0, 376.0, 232)
	if not await _settle(40.0):
		push_error("Woodland failed to settle")
		quit(1)
		return
	await _sweep("walk", 40.0, 40.0, 240, 16.0)
	var result = {
		"device": RenderingServer.get_video_adapter_name(),
		"mode": "forced" if forced else "live", "width": view.size.x, "height": view.size.y,
		"summary": _summarize(), "samples": frames
	}
	var out = FileAccess.open(directory.path_join("zoom.json"), FileAccess.WRITE)
	if not out:
		push_error("Cannot write benchmark data")
		quit(1)
		return
	out.store_string(JSON.stringify(result, "\t") + "\n")
	out.close()
	print("ZOOM_BENCH_RESULT: PASS")
	quit()
