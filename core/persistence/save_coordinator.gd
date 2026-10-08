class_name SaveCoordinator
extends Node

signal finished(result: Dictionary)

# One in-flight write, no unbounded request queue. Autosaves coalesce by waiting
# for the next idle frame; shutdown waits for idle and captures the final state.
var last_result: Dictionary = {}
var _thread: Thread
var _capture = SaveCapture.new()
var _store = SaveDatabase.new()
var _tokens: Dictionary = {}
var _blocked: Dictionary = {}
var _directory: String
var _job_kind: String = "save"

func block(directory: String, message: String) -> void:
	_blocked[_key(directory)] = message

func is_busy() -> bool:
	return _thread != null

func adopt_loaded(directory: String, result: Dictionary) -> void:
	var key = _key(directory)
	_tokens[key] = result.get("token", {}).duplicate(true)
	if result.get("write_blocked", false):
		_blocked[key] = result.get("warning", "Recovered saves require a new save directory.")
	else:
		_blocked.erase(key)
	_capture.clear()

func save(directory: String, world: WorldData, camera: Dictionary, tick: int, paused: bool, retention: int = SaveDatabase.DEFAULT_RETENTION) -> Dictionary:
	var error = begin_save(directory, world, camera, tick, paused, retention)
	if error != OK:
		return last_result
	return await finished

func begin_save(directory: String, world: WorldData, camera: Dictionary, tick: int, paused: bool, retention: int = SaveDatabase.DEFAULT_RETENTION) -> Error:
	var allowed = _can_save(directory, world)
	if allowed.error != OK:
		last_result = allowed
		return allowed.error
	_directory = _key(directory)
	_job_kind = "save"
	var capture = _capture.capture(world, camera, tick, paused)
	_thread = Thread.new()
	var error = _thread.start(_store.write.bind(_directory, capture, _tokens.get(_directory, {}).duplicate(true), retention))
	if error != OK:
		_thread = null
		last_result = SaveService.failure(error, "Could not start the save worker")
	return error

func load_game(directory: String, registry: ContentRegistry) -> Dictionary:
	if is_busy():
		return SaveService.failure(ERR_BUSY, "A persistence operation is already running")
	_job_kind = "load"
	_directory = _key(directory)
	_thread = Thread.new()
	var error = _thread.start(SaveService.load_game.bind(_directory, registry))
	if error != OK:
		_thread = null
		return SaveService.failure(error, "Could not start the load worker")
	return await finished

# Explicitly blocking utility for tools; UI paths call save() instead.
func save_blocking(directory: String, world: WorldData, camera: Dictionary, tick: int, paused: bool, retention: int = SaveDatabase.DEFAULT_RETENTION) -> Dictionary:
	var allowed = _can_save(directory, world)
	if allowed.error != OK:
		last_result = allowed
		return allowed
	_directory = _key(directory)
	_job_kind = "save"
	var result = _store.write(_directory, _capture.capture(world, camera, tick, paused), _tokens.get(_directory, {}).duplicate(true), retention)
	_accept(result)
	return result

func wait_idle() -> void:
	if is_busy():
		await finished

func _can_save(directory: String, world: WorldData) -> Dictionary:
	if is_busy():
		return SaveService.failure(ERR_BUSY, "A save is already running")
	if not world:
		return SaveService.failure(ERR_UNCONFIGURED, "No world to save")
	if _blocked.has(_key(directory)):
		return SaveService.failure(ERR_FILE_CORRUPT, _blocked[_key(directory)])
	return {"error": OK}

func _process(_delta: float) -> void:
	if _thread and not _thread.is_alive():
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_accept(result)
		finished.emit(result)

func _accept(result: Dictionary) -> void:
	last_result = result.duplicate()
	last_result.erase("world")
	if result.error == OK and _job_kind == "save":
		_tokens[_directory] = result.token.duplicate(true)

static func _key(directory: String) -> String:
	return ProjectSettings.globalize_path(directory).simplify_path()

func _exit_tree() -> void:
	if _thread:
		# A scene replacement cannot abandon a connection or partially written job.
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_accept(result)
