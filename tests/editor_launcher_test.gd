extends SceneTree

const Controller = preload("res://addons/local_cluster/controller.gd")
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
	if "--unit-only" in OS.get_cmdline_user_args():
		_finish()
		return
	var listener = TCPServer.new()
	check(listener.listen(0, "127.0.0.1") == OK, "find a private test gateway port")
	var port = listener.get_local_port()
	listener.stop()
	var controller = Controller.new()
	var options = {"directory": ProjectSettings.globalize_path("res://.cluster/editor-test-" + suffix), "hosts": 1, "workers": 2, "port": port, "tls": true, "python": Controller.default_python()}
	check(controller.start("cluster", options), "Godot starts the Python bridge without blocking")
	var ready = await wait_phase(controller, ["ready", "failed"])
	check(ready and controller.ready(), "real TLS gateway, PostgreSQL and host report readiness: " + str(controller.snapshot))
	if controller.ready():
		check(controller.snapshot.services.size() == 3 and "--tls-ca" in controller.snapshot.client_args, "service statuses and verified TLS arguments reach the editor")
		controller.stop()
		check(await wait_phase(controller, ["stopped", "failed"]), "graceful stop completes through the nonblocking bridge")
		check(controller.snapshot.phase == "stopped" and not FileAccess.file_exists(options.directory + "/running.json"), "stopping removes only live process state and preserves the world")
	controller.dispose()
	_finish()

func _finish():
	print("EDITOR_LAUNCHER_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
