extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 60
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	await game.session.new_world(512, 12345)
	var renderer: WorldRenderer = game.map.renderer
	var points = [Vector2(-1200,-1200), Vector2(1200,-1200), Vector2(1200,1200), Vector2(-1200,1200), Vector2(-1200,-1200)]
	game.camera.position = points[0]
	game.camera.force_update_scroll()
	for _frame in range(600):
		await process_frame
		if renderer.is_idle():
			break
	if not renderer.is_idle():
		push_error("STREAMING: initial view failed to settle")
		quit(1)
		return
	renderer.set_process(false)
	var cpu_costs: Array[float] = []
	var frame_times: Array[float] = []
	var missing_frames = 0
	var last_frame = Time.get_ticks_usec()
	var progress = 0.0
	var graphical = DisplayServer.get_name() != "headless"
	while progress < 8.0:
		await process_frame
		var now = Time.get_ticks_usec()
		var elapsed = (now - last_frame) / 1000000.0
		last_frame = now
		frame_times.append(elapsed * 1000)
		# 2400 world pixels/s: twice the camera's normal movement speed.
		progress = minf(8.0, progress + elapsed)
		var leg = int(progress) % 4
		game.camera.position = points[leg].lerp(points[leg + 1], fmod(progress, 1.0))
		game.camera.force_update_scroll()
		var started = Time.get_ticks_usec()
		renderer._process(elapsed)
		cpu_costs.append((Time.get_ticks_usec() - started) / 1000.0)
		var half = root.get_visible_rect().size * 0.5 / game.camera.zoom
		var first = WorldData.chunk_at(Vector2i(((game.camera.get_screen_center_position() - half) / 8).floor()))
		var last = WorldData.chunk_at(Vector2i(((game.camera.get_screen_center_position() + half - Vector2.ONE) / 8).floor()))
		var missing = false
		var missing_coords: Array[Vector2i] = []
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				if not renderer.active_chunks.has(Vector2i(x, y)):
					missing = true
					missing_coords.append(Vector2i(x, y))
		if missing:
			if missing_frames < 3:
				print("STREAM_MISSING ", {"progress": progress, "chunks": missing_coords, "desired": renderer._last_rect, "jobs": renderer._jobs.keys()})
			missing_frames += 1
		if graphical:
			RenderingServer.force_draw(false)
	cpu_costs.sort()
	frame_times.sort()
	var result = {"rendered": graphical, "frames": cpu_costs.size(), "speed_world_px_s": 2400, "missing_visible_frames": missing_frames, "renderer_p95_ms": cpu_costs[int(cpu_costs.size() * 0.95)], "renderer_max_ms": cpu_costs[-1], "frame_p95_ms": frame_times[int(frame_times.size() * 0.95)], "cache_size": renderer._cache.size(), "cache_hits": renderer.cache_hits, "nodes": get_node_count()}
	print("STREAM_STRESS ", JSON.stringify(result))
	if missing_frames > 0 or renderer._cache.size() > renderer.max_cached_chunks:
		push_error("STREAMING: visible coverage or cache budget failed")
	quit(0 if missing_frames == 0 and renderer._cache.size() <= renderer.max_cached_chunks else 1)
