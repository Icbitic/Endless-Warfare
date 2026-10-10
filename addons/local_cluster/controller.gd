@tool
extends RefCounted

const TERMINAL = ["stopped", "failed", "built", "removed"]
var snapshot: Dictionary = {"phase": "stopped", "detail": "Click Run Client to start a local world."}
var session_directory = ""
var map_directory = ProjectSettings.globalize_path("res://.cluster/editor")
var _bridge: Dictionary = {}
var _early_errors = ""

static func default_python() -> String:
	var configured = OS.get_environment("PYTHON_BIN")
	if not configured.is_empty() and FileAccess.file_exists(configured):
		return configured
	for path in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]:
		if FileAccess.file_exists(path):
			return path
	return "python3"

func busy() -> bool:
	return not _bridge.is_empty()

func ready() -> bool:
	return busy() and snapshot.get("phase") == "ready"

func start(mode: String, options: Dictionary) -> bool:
	if busy():
		return false
	var root = ProjectSettings.globalize_path("res://")
	var directory: String = options.get("directory", root.path_join(".cluster/editor"))
	map_directory = directory
	session_directory = directory.path_join("sessions").path_join(str(Time.get_unix_time_from_system()) + "-" + Crypto.new().generate_random_bytes(4).hex_encode())
	DirAccess.make_dir_recursive_absolute(session_directory)
	var args = PackedStringArray([root.path_join("tools/editor_cluster.py"), mode,
		"--directory", directory, "--session", session_directory,
		"--parent-pid", str(OS.get_process_id()), "--godot", OS.get_executable_path(),
		"--hosts", str(options.get("hosts", 3)), "--workers", str(options.get("workers", 2)),
		"--port", str(options.get("port", 24567)), "--seed", str(options.get("seed", 12345))])
	if options.get("tls", true):
		args.append("--tls")
	_bridge = OS.execute_with_pipe(options.get("python", default_python()), args, false)
	_early_errors = ""
	var phases = {"build": "building", "remove_map": "removing", "cluster": "starting"}
	var details = {"build": "Building native code…", "remove_map": "Removing the saved local map…", "cluster": "Starting local servers…"}
	snapshot = {"phase": phases[mode], "detail": details[mode]}
	_refresh_map()
	if _bridge.is_empty():
		snapshot = {"phase": "failed", "detail": "Could not start Python. Check the Python executable field."}
		return false
	return true

func send(operation: String):
	if not _bridge.is_empty():
		var pipe: FileAccess = _bridge.stdio
		pipe.store_string(JSON.stringify({"op": operation}) + "\n")
		pipe.flush()

func stop():
	if busy() and snapshot.get("phase") != "removing":
		send("stop")
		snapshot.phase = "stopping"
		snapshot.detail = "Stopping owned processes; the world stays saved…"

func poll():
	if _bridge.is_empty():
		_refresh_map()
		return
	var stderr_pipe: FileAccess = _bridge.stderr
	_early_errors = (_early_errors + stderr_pipe.get_buffer(4096).get_string_from_utf8()).right(8192)
	var path = session_directory.path_join("status.json")
	if FileAccess.file_exists(path):
		var status = JSON.parse_string(FileAccess.get_file_as_string(path))
		if status is Dictionary:
			snapshot = status
	if not OS.is_process_running(_bridge.pid):
		if snapshot.get("phase") not in TERMINAL:
			snapshot.phase = "failed"
			snapshot.detail = "Launcher exited unexpectedly. " + _early_errors.strip_edges()
		_close_pipes()
		_refresh_map()

func _refresh_map():
	var value = {"exists": FileAccess.file_exists(map_directory.path_join("postgres/PG_VERSION")), "directory": map_directory}
	var path = map_directory.path_join("map.json")
	if value.exists and FileAccess.file_exists(path):
		var metadata = JSON.parse_string(FileAccess.get_file_as_string(path))
		if metadata is Dictionary and metadata.get("seed") is float:
			value.seed = int(metadata.seed)
	snapshot.map = value

func read_log(source: String) -> String:
	var path: String = snapshot.get("logs", {}).get(source, session_directory.path_join("launcher.log"))
	if not FileAccess.file_exists(path):
		return "Waiting for log output…"
	var file = FileAccess.open(path, FileAccess.READ)
	if not file:
		return "Could not open " + path
	var length = file.get_length()
	if length > 65536:
		file.seek(length - 65536)
		file.get_line() # Start at a complete UTF-8 line.
	return file.get_buffer(file.get_length() - file.get_position()).get_string_from_utf8()

func dispose():
	# Closing stdin also requests cleanup if the editor exits during startup.
	if busy():
		send("stop")
		_close_pipes()

func _close_pipes():
	for key in ["stdio", "stderr"]:
		var pipe = _bridge.get(key)
		if pipe:
			pipe.close()
	_bridge.clear()
