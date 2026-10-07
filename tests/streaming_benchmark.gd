extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	await game.session.new_world(512, 12345)
	game.camera.position_smoothing_enabled = false
	var renderer = game.map.renderer
	for _frame in range(600):
		await process_frame
		if renderer.is_idle():
			break
	renderer.set_process(false)
	var costs: Array[float] = []
	var frame_times: Array[float] = []
	var last_frame = Time.get_ticks_usec()
	var points = [Vector2(-1200,-1200),Vector2(1200,-1200),Vector2(1200,1200),Vector2(-1200,1200),Vector2(-1200,-1200)]
	for i in range(480):
		await process_frame
		var now = Time.get_ticks_usec()
		frame_times.append((now - last_frame) / 1000.0)
		last_frame = now
		var leg = (i / 60) % 4
		game.camera.position = points[leg].lerp(points[leg + 1], (i % 60) / 60.0)
		game.camera.force_update_scroll()
		var started = Time.get_ticks_usec()
		renderer._process(1.0 / 60.0)
		costs.append((Time.get_ticks_usec() - started) / 1000.0)
	costs.sort()
	frame_times.sort()
	print("STREAM_BENCHMARK ", JSON.stringify({"frames":costs.size(),"renderer_p50_ms":costs[240],"renderer_p95_ms":costs[456],"renderer_max_ms":costs[-1],"frame_p95_ms":frame_times[456],"nodes":get_node_count(),"active_chunks":renderer.active_chunks.size()}))
	quit()
