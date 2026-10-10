extends SceneTree

const Controller = preload("res://addons/local_cluster/controller.gd")
const ClusterPanel = preload("res://addons/local_cluster/panel.gd")
const LaunchArguments = preload("res://addons/local_cluster/launch_arguments.gd")
var failures = 0

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)
	else:
		print("PASS: ", message)

func wait_phase(controller, phases: Array, timeout: float = 90.0) -> bool:
	var deadline = Time.get_ticks_msec() + int(timeout * 1000)
	while Time.get_ticks_msec() < deadline:
		controller.poll()
		if controller.snapshot.get("phase") in phases and (controller.snapshot.get("phase") == "ready" or not controller.busy()):
			return true
		await create_timer(0.05).timeout
	return false

func _run():
	var arguments = LaunchArguments.for_client(PackedStringArray(["--remote-debug", "tcp://127.0.0.1:6007", "--", "--connect", "old:9999", "--tls", "--identity-profile", "old-player", "--other", "retained"]), PackedStringArray(["--connect", "127.0.0.1:24567", "--tls-ca", "/path with spaces/server.crt"]), "editor-player-1")
	check(arguments.slice(0, 3) == PackedStringArray(["--remote-debug", "tcp://127.0.0.1:6007", "--"]), "editor debugger flags survive local launch arguments")
	check(arguments.count("--connect") == 1 and "old:9999" not in arguments and "retained" in arguments and "/path with spaces/server.crt" in arguments, "local options replace stale connection flags without losing other user arguments")
	check(LaunchArguments.for_client(PackedStringArray(), PackedStringArray(["--connect", "local:24567"]), "player-1")[0] == "--", "user arguments always have the Godot separator")
	check(not PlayerIdentity.valid_profile("../../player") and not PlayerIdentity.valid_profile("UPPER") and PlayerIdentity.valid_profile("editor-player-2"), "test profiles cannot escape the identity directory")
	var suffix = Crypto.new().generate_random_bytes(4).hex_encode()
	var profiles = ["test-" + suffix + "-1", "test-" + suffix + "-2"]
	var first = PlayerIdentity.load_local(profiles[0])
	var second = PlayerIdentity.load_local(profiles[1])
	check(first != second and first == PlayerIdentity.load_local(profiles[0]), "test players have distinct persistent credentials")
	for profile in profiles:
		var path = "user://identities/" + profile + ".identity"
		check(FileAccess.get_unix_permissions(path) == 384, "test bearer credentials are owner-only")
		DirAccess.remove_absolute(path)
	await _check_map_panel()
	if "--unit-only" in OS.get_cmdline_user_args():
		_finish()
		return
	var listener = TCPServer.new()
	check(listener.listen(0, "127.0.0.1") == OK, "find a private test gateway port")
	var port = listener.get_local_port()
	listener.stop()
	var controller = Controller.new()
	var options = {"directory": ProjectSettings.globalize_path("res://.cluster/editor-test-" + suffix), "hosts": 1, "workers": 2, "port": port, "seed": 42, "tls": true, "python": Controller.default_python()}
	check(controller.start("cluster", options), "Godot starts the Python bridge without blocking")
	var ready = await wait_phase(controller, ["ready", "failed"])
	check(ready and controller.ready(), "real TLS gateway, PostgreSQL and host report readiness: " + str(controller.snapshot))
	if controller.ready():
		check(controller.snapshot.services.size() == 3 and "--tls-ca" in controller.snapshot.client_args, "service statuses and verified TLS arguments reach the editor")
		check(controller.snapshot.map.exists and int(controller.snapshot.map.seed) == 42, "saved map metadata and its chosen seed reach the editor")
		controller.stop()
		check(await wait_phase(controller, ["stopped", "failed"]), "graceful stop completes through the nonblocking bridge")
		check(controller.snapshot.phase == "stopped" and not FileAccess.file_exists(options.directory + "/running.json"), "stopping removes only live process state and preserves the world")
		check(controller.start("remove_map", options), "map removal uses the same nonblocking bridge")
		check(await wait_phase(controller, ["removed", "failed"]) and controller.snapshot.phase == "removed", "removal has a distinct successful terminal phase: " + str(controller.snapshot))
		check(not controller.snapshot.map.exists and not FileAccess.file_exists(options.directory + "/postgres/PG_VERSION"), "removed map disappears from the panel and disk")
	controller.dispose()
	_finish()

func _check_map_panel():
	var panel = ClusterPanel.new()
	root.add_child(panel)
	await process_frame
	var operations: Array[String] = []
	panel.command.connect(func(operation): operations.append(operation))
	panel.update_status({"phase": "stopped", "map": {"exists": false}}, false, false)
	check(panel.seed.editable and panel._buttons.remove_map.disabled, "a new map permits seed selection and cannot be removed")
	panel.update_status({"phase": "stopped", "map": {"exists": true, "seed": 99}}, false, false)
	check(not panel.seed.editable and int(panel.seed.value) == 99 and not panel._buttons.remove_map.disabled, "a saved map pins its seed and offers removal")
	panel._buttons.remove_map.pressed.emit()
	check(panel.remove_dialog.visible and operations.is_empty(), "remove map opens a confirmation without deleting anything")
	panel.remove_dialog.hide()
	panel.remove_dialog.confirmed.emit()
	check(operations == ["remove_map"], "confirmed removal targets the saved editor map")
	for state in [[true, false], [false, true]]:
		panel.update_status({"phase": "ready", "map": {"exists": true}}, state[0], state[1])
		check(panel._buttons.remove_map.disabled, "running servers or client prevent map removal")
	panel.update_status({"phase": "removing", "map": {"exists": true}}, true, false)
	check(panel._buttons.run.disabled and panel._buttons.start.disabled and panel._buttons.stop.disabled, "removal cannot race play, startup or a second operation")
	panel.free()

func _finish():
	print("EDITOR_LAUNCHER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
