extends SceneTree

# Exercise cold, continuously retargeted camera work. Waiting for every scale
# to settle first hides readiness feedback loops and preview starvation.
var view: SubViewport
var renderer: WorldRenderer
var directory = "res://builds/validation/zoom_responsiveness_test"
var samples: Array[Dictionary] = []
var failures = 0
var started: int
var previous_frame: int
var frame_tick: FrameTick
var recording = false

class FrameTick:
	extends Node
	signal finished
	func _process(_delta: float) -> void: finished.emit()

func _initialize() -> void: call_deferred("_run")

func show_width(width: float, focus: Vector2 = Vector2(187,210)) -> void:
	var zoom = view.size.x / (width * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom

func sample(phase: String) -> void:
	var now = Time.get_ticks_usec()
	var stats = renderer.stats()
	samples.append({"phase":phase,"msec":(now-started)/1000.0,"frame_msec":(now-previous_frame)/1000.0,
		"width":renderer.view_width_cells(),"weight":renderer.overview_weight,"scale_target":renderer._overview_target,
		"target":renderer._presentation_target(),"gaps":renderer._detail_gap_count(),"complete":renderer.has_complete_coverage(),
		"has_landscape":renderer._overview.has_image(),"warming":renderer._foliage_pass.output_is_warming(),
		"work_msec":renderer.last_work_usec/1000.0,"workers":stats.workers,"ready":stats.ready,"built":stats.built})
	previous_frame = now
	if recording and phase != "startup" and samples.size() % 4 == 0:
		view.get_texture().get_image().save_png(directory.path_join("frames/%04d.png" % samples.size()))

func step(phase: String) -> void:
	await frame_tick.finished
	RenderingServer.force_draw(false)
	sample(phase)

func wait_ready(phase: String) -> float:
	var begin = Time.get_ticks_usec()
	while Time.get_ticks_usec()-begin < 45000000:
		await step(phase)
		if renderer.is_idle(): return (Time.get_ticks_usec()-begin)/1000.0
	failures += 1
	push_error("ZOOM_RESPONSIVENESS: timed out in " + phase)
	return (Time.get_ticks_usec()-begin)/1000.0

func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	recording = "--record" in OS.get_cmdline_user_args()
	if recording: DirAccess.make_dir_recursive_absolute(directory.path_join("frames"))
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	frame_tick = FrameTick.new()
	frame_tick.process_priority = 20
	root.add_child(frame_tick)
	renderer.set_animation_time(0.0)
	show_width(60)
	renderer.bind_world(IslandFixture.survey().world)
	started = Time.get_ticks_usec()
	previous_frame = started
	var startup_ms = await wait_ready("startup")
	for i in range(61):
		await process_frame
		show_width(lerpf(60.0,360.0,float(i)/60.0))
		await step("zoom-out")
	var out_ms = await wait_ready("out-hold")
	for i in range(80):
		await process_frame
		show_width(300.0,Vector2(187.0+i*1.6,210))
		await step("pan")
	var pan_ms = await wait_ready("pan-hold")
	show_width(650)
	await wait_ready("wide")
	for i in range(61):
		await process_frame
		show_width(lerpf(650.0,100.0,float(i)/60.0),Vector2(270,250))
		await step("zoom-in")
	var in_ms = await wait_ready("in-hold")
	var feedback = 0
	for entry in samples:
		if entry.phase != "startup" and entry.has_landscape and absf(entry.target-entry.scale_target)>0.001:
			feedback += 1
	if feedback > 0:
		failures += 1
		push_error("ZOOM_RESPONSIVENESS: chunk readiness must not retarget the entire scene")
	var warm_frames = samples.filter(func(entry): return entry.warming and entry.has_landscape).size()
	if warm_frames == 0:
		failures += 1
		push_error("ZOOM_RESPONSIVENESS: test must exercise native chunk reveals over live coverage")
	RenderingServer.force_draw(false)
	view.get_texture().get_image().save_png(directory.path_join("final.png"))
	var report = {"failures":failures,"readiness_retargets":feedback,"local_reveal_frames":warm_frames,"startup_ms":startup_ms,"zoom_out_hold_ms":out_ms,
		"pan_hold_ms":pan_ms,"zoom_in_hold_ms":in_ms,"samples":samples}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("ZOOM_RESPONSIVENESS_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify({"retargets":feedback,
		"startup_ms":startup_ms,"out_ms":out_ms,"pan_ms":pan_ms,"in_ms":in_ms}))
	quit(int(failures > 0))
