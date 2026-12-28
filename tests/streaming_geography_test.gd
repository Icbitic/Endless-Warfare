extends SceneTree

# Hold native uploads to one worker and jump across the complete island. The
# terrain preview must keep the real coast classified while meshes catch up.
var view: SubViewport
var renderer: WorldRenderer
var samples: Array[Dictionary] = []
var failures = 0
var incomplete_frames = 0
var directory = "res://builds/validation/streaming_geography_test"

func _initialize() -> void: call_deferred("run")

func focus(point: Vector2) -> void:
	var zoom = 1280.0 / (90.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(640,400) - point * WorldTypes.CELL_SIZE * zoom

func step() -> void:
	await process_frame
	RenderingServer.force_draw(false)

func run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.max_worker_jobs = 1
	view.add_child(renderer)
	renderer.set_animation_time(0)
	focus(Vector2(290,160))
	renderer.bind_world(IslandFixture.create(99,null,true).world)
	var deadline = Time.get_ticks_msec() + 30000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await step()
	if not renderer.is_idle():
		failures += 1
		push_error("STREAMING_GEOGRAPHY: initial fixture did not settle")
	focus(Vector2(130,245))
	for frame in range(45):
		await step()
		if not renderer._overview.has_coverage(renderer.visible_cell_rect()): incomplete_frames += 1
		samples.append({"frame":frame,"view":str(renderer.visible_cell_rect()),"cover":str(renderer._overview._cover),
			"gaps":renderer._detail_gap_count(),"geography_coverage":renderer._overview.has_coverage(renderer.visible_cell_rect())})
		if frame % 2 == 0: view.get_texture().get_image().save_png(directory.path_join("%02d.png" % frame))
	if incomplete_frames > 0:
		failures += 1
		push_error("STREAMING_GEOGRAPHY: camera crossed into an unclassified sea backdrop")
	var report = {"failures":failures,"incomplete_frames":incomplete_frames,"mesh_workers":1,"samples":samples}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("STREAMING_GEOGRAPHY_RESULT: ","PASS" if failures == 0 else "FAIL","; incomplete_frames=",incomplete_frames)
	quit(int(failures > 0))
