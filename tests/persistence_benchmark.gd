extends SceneTree

var failures = 0

func _initialize():
	call_deferred("_run")

func _run():
	var directory = "user://save-benchmark-" + str(OS.get_process_id())
	var world = WorldData.new(512, 12345)
	TerrainGenerator.new().generate(world)
	var coordinator = SaveCoordinator.new()
	root.add_child(coordinator)
	var frames = [0]
	var heartbeat = func(): frames[0] += 1
	process_frame.connect(heartbeat)
	var first = await coordinator.save(directory, world, {}, 1, false)
	if first.error != OK or frames[0] < 2:
		failures += 1
		push_error("PERSISTENCE BENCHMARK: first save or main-thread heartbeat failed")
	var second = await coordinator.save(directory, world, {}, 2, false)
	if second.error != OK or second.encoded_chunks != 0 or second.stored_chunks != 0:
		failures += 1
		push_error("PERSISTENCE BENCHMARK: unchanged save did not reuse chunks")
	var loaded = await coordinator.load_game(directory, world.content)
	if loaded.error != OK or loaded.world.snapshot() != world.snapshot() or loaded.tick != 2:
		failures += 1
		push_error("PERSISTENCE BENCHMARK: background load did not restore complete world")
	process_frame.disconnect(heartbeat)
	print("PERSISTENCE_BENCHMARK: ", JSON.stringify({"size": 512, "chunks": world.chunks.size(), "first_capture_ms": first.get("capture_usec", 0) / 1000.0, "first_total_ms": first.get("duration_usec", 0) / 1000.0, "unchanged_capture_ms": second.get("capture_usec", 0) / 1000.0, "unchanged_total_ms": second.get("duration_usec", 0) / 1000.0, "main_thread_frames": frames[0], "database_bytes": FileAccess.get_file_as_bytes(directory.path_join(SaveService.FILE_NAME)).size(), "failures": failures}))
	coordinator.queue_free()
	await process_frame
	ModFixture.remove_tree(directory)
	quit(0 if failures == 0 else 1)
