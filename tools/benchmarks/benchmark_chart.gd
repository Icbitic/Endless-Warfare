extends SceneTree

# Site shared with chart_zoom_test. That test checks actual land pixels
# under delayed delivery. Keep GPU readback out of the timed runs here.
const HARBOR := Vector2i(103644, -15960)
var game
var renderer: WorldRenderer
var samples: Array[Dictionary] = []
var misses := 0
var fast_pan := false

func _initialize() -> void:
	call_deferred("_run")

func _aim(cell: Vector2i, width: float) -> void:
	var camera: WorldCamera = game.camera
	camera.zoom = Vector2.ONE * root.get_visible_rect().size.x / (width * WorldTypes.CELL_SIZE)
	camera.target_zoom = camera.zoom
	camera.teleport_to_cell(cell)

func _frame() -> void:
	await process_frame
	RenderingServer.force_draw(false, 1.0 / 60.0)

func _settle(width: float) -> bool:
	_aim(HARBOR,width)
	var deadline := Time.get_ticks_msec() + 30000
	await _frame()
	while not renderer._overview.is_idle():
		if Time.get_ticks_msec() >= deadline: return false
		await _frame()
	return true

func _route(label: String, start: Vector2i, stop: Vector2i, widest: float, closest: float, count: int, drag := false) -> void:
	_aim(start, widest)
	for frame in 140: await _frame()
	var pages: MapPages = game.session.world.pages
	var bytes: int = pages.received_bytes
	var times := PackedInt64Array()
	var steps := {}
	var uncovered := 0
	var chart := renderer._overview
	var initial_stride: int = chart._stride
	var lost_detail := 0
	var over_budget := 0
	var begin := Time.get_ticks_usec()
	var previous := begin
	for i in count:
		if fast_pan:
			var motion = Vector2(20.0,0.0).rotated(0.22*sin(i*0.031))
			game.camera._pan_by(motion if i%240 < 120 else -motion)
		elif drag:
			game.camera._pan_by(Vector2(8.0*cos(i*0.024),2.9*sin(i*0.021)))
		else:
			var t := float(i + 1) / count
			var phase := sin(t * PI)
			_aim(Vector2i(Vector2(start).lerp(Vector2(stop), t)), widest * pow(closest / widest, phase * phase))
		await _frame()
		if not renderer.has_complete_coverage(): uncovered += 1
		var stride: int = chart._stride
		if drag and (stride != initial_stride or not chart._cover.has_point(chart._cells.get_center())
				or chart._material.get_shader_parameter("layer_opacity") < 0.999):
			lost_detail += 1
		steps[stride] = steps.get(stride, 0) + 1
		var now := Time.get_ticks_usec()
		times.append(now - previous)
		if now - previous > 1000000.0 / 60.0: over_budget += 1
		previous = now
	times.sort()
	samples.append({
		"route": label, "frames": count, "fps": count * 1000000.0 / (previous - begin),
		"p95_ms": times[ceili(count * 0.95) - 1] * 0.001,
		"p99_ms": times[ceili(count * 0.99) - 1] * 0.001, "median_ms": times[count / 2] * 0.001,
		"worst_ms": times[-1] * 0.001, "over_budget": over_budget, "uncovered": uncovered,
		"strides": steps, "page_bytes": pages.received_bytes - bytes, "lost_detail": lost_detail,
	})
	misses += uncovered
	if lost_detail:
		push_error("%s lost detail for %d frames: %s" % [label,lost_detail,steps])
		misses += lost_detail
	print(JSON.stringify(samples.back()))

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	Engine.max_fps = 60
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	current_scene = game
	game.camera.input_enabled = false
	renderer = game.map.renderer
	game.session.local_player_token = Crypto.new().generate_random_bytes(32).hex_encode()
	game.session.world_replaced.connect(func(world): world.pages.archive_dir = args[2])
	var start := Time.get_ticks_msec()
	game.session.connect_to_server("127.0.0.1", int(args[0]))
	while game.session.world == null or renderer.chart_progress() < 1.0 or not renderer.has_complete_coverage(false):
		if Time.get_ticks_msec() - start > 125000:
			push_error("Chart load timed out")
			quit(1)
			return
		await process_frame
	await renderer.prepare_wide_view()
	var ready_ms := Time.get_ticks_msec() - start
	var survey: Dictionary = game.session.world.pages.stats()
	RenderingServer.render_loop_enabled = false
	Engine.max_fps = int(args[3])
	fast_pan = args.has("fast-pan")
	if fast_pan:
		renderer.environment.fixed_days = 10.55 - WorldGeography.longitude(HARBOR.x)/360.0
	else:
		await _zoom_routes()
	# The regular route also primes a coarser neighbour before the first drag.
	var widths = [520,860,360,290,248,210] if fast_pan else [5200,2600,860,520]
	for width in widths:
		if not await _settle(width):
			push_error("Harbour did not settle at %s" % width)
			quit(1)
			return
		if width == 5200: continue
		var label = "harbour drag" if width == 2600 else "island drag %d" % width
		if fast_pan: label = "fast pan %d" % width
		await _route(label,HARBOR,HARBOR,width,width,252 if fast_pan else 275,true)
	var result := FileAccess.open(args[1].path_join("chart.json"), FileAccess.WRITE)
	if not result:
		push_error("Cannot write chart report")
		quit(1)
		return
	result.store_string(JSON.stringify({
		"adapter": RenderingServer.get_video_adapter_name(), "size": str(root.size),
		"canvas": str(root.get_visible_rect().size), "limit": Engine.max_fps, "samples": samples,
		"ready_ms": ready_ms, "survey": survey, "misses": misses,
	}, "\t"))
	result.close()
	print("CHART_RESULT ", "PASS" if misses == 0 else "FAIL")
	quit(int(misses > 0))

func _zoom_routes() -> void:
	const SPAN = WorldGeography.CIRCUMFERENCE
	await _route("fixed", Vector2i.ZERO, Vector2i.ZERO, SPAN, SPAN, 480)
	await _route("whole world", Vector2i.ZERO, Vector2i(SPAN, 0), SPAN, SPAN, 800)
	await _route("wrap and zoom", Vector2i(621000, -94000), Vector2i(961000, 90000), 720000, 52000, 540)
	await _route("harbour zoom", HARBOR, HARBOR, 312000, 1150, 520)
	var delta := Vector2i(14800, 5000)
	await _route("island sweep", HARBOR - delta, HARBOR + delta, 12800, 1850, 420)
	await _route("local refinement", HARBOR, HARBOR + Vector2i(400, 140), 4900, 780, 420)
