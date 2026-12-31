extends SceneTree

var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("DESTINATION_PREFETCH: " + message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var view = SubViewport.new()
	view.size = Vector2i(1280,800)
	root.add_child(view)
	var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.set_process(false)
	view.add_child(renderer)
	var world = WorldData.new(0,99)
	world.generation_info = {"streaming":true}
	renderer.scale = Vector2.ONE*.01
	renderer.bind_world(world)
	var initial = renderer.terrain_interest()
	check(renderer.overview_active and initial.terrain.is_empty(), "moving/waiting wide cameras do not immediately generate detail")
	renderer._destination_since_usec -= renderer.DESTINATION_PAUSE_USEC
	var focus = renderer.view_center_cell()
	# Move one cell without leaving the same chunk.
	var direction = 1.0 if posmod(focus.x,WorldTypes.CHUNK_SIZE) > 0 else -1.0
	renderer.position.x += direction*renderer.scale.x*WorldTypes.CELL_SIZE
	check(WorldData.chunk_at(renderer.view_center_cell()) == WorldData.chunk_at(focus), "test stays within one chunk")
	check(renderer.terrain_interest().terrain.is_empty(), "moving within the same chunk defers destination work")
	renderer._destination_since_usec -= renderer.DESTINATION_PAUSE_USEC
	var warmed = renderer.terrain_interest()
	check(warmed.meshes.size()==1 and warmed.terrain.size()==9, "a paused wide destination requests only one data halo")
	check(renderer.interest.meshes.is_empty() and renderer._jobs.is_empty(), "destination prefetch creates no detailed meshes")
	var previous = warmed.terrain.duplicate()
	renderer.position += Vector2(10000,10000)
	check(renderer.terrain_interest().terrain.is_empty(), "moving to a different destination cancels the old prefetch")
	renderer._destination_since_usec -= renderer.DESTINATION_PAUSE_USEC
	check(renderer.terrain_interest().terrain != previous, "the next pause targets the new position")
	renderer.scale = Vector2.ONE*2.0
	renderer._update_overview_mode()
	check(renderer.terrain_interest() == renderer.interest, "zoom-in returns ordinary authoritative detail demand")
	for width in [290.0,210.0,194.0,180.0,194.0,204.0]:
		renderer.scale = Vector2.ONE * view.size.x / (width*WorldTypes.CELL_SIZE)
		renderer._update_overview_mode()
		check(renderer._overview_target in [0.0,1.0], "a stationary zoom never holds both streamed renderers open")
		check(world.pages.map_only == renderer.overview_active, "extra page bandwidth only during map viewing")
		if width != 194.0: check(renderer.overview_active == (width >= 200.0), "streamed island handoff at %s" % width)
	check(LandscapeTransition.streamed_weight(194.0,true) == 1.0 and LandscapeTransition.streamed_weight(194.0,false) == 0.0,
		"a small zoom reversal retains the current view")
	renderer.editing_terrain = true
	renderer._update_overview_mode()
	check(not renderer.overview_active and renderer.terrain_interest() == renderer.interest,
		"the editor retains its native terrain at island zoom")
	view.queue_free()
	await process_frame
	print("DESTINATION_PREFETCH_RESULT: ","PASS" if failures==0 else "FAIL","; failures=",failures)
	quit(int(failures>0))
