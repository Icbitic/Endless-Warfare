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
	world.generation_info = {"streaming":ProceduralTerrain.descriptor()}
	renderer.scale = Vector2.ONE*.01
	renderer.bind_world(world)
	var initial = renderer.terrain_interest()
	check(renderer.overview_active and initial.terrain.is_empty(), "moving/waiting wide cameras do not immediately generate detail")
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
	view.queue_free()
	await process_frame
	print("DESTINATION_PREFETCH_RESULT: ","PASS" if failures==0 else "FAIL","; failures=",failures)
	quit(int(failures>0))
