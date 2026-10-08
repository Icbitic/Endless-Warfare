extends Node

signal game_saved
signal game_loaded
signal game_ready
signal save_failed(result: Dictionary)
signal close_failed(result: Dictionary)

@export var auto_start: bool = true
@export var mod_roots: Array[String] = ["res://mods", "user://mods"]
@onready var session: GameSession = $Session
@onready var map = $World/Map
@onready var camera: WorldCamera = $Camera2D
@onready var mod_manager: ModManager = $ModManager
@onready var desktop_shortcuts: DesktopShortcuts = $DesktopShortcuts
var _busy: bool = false
var _mods_ready: bool = true
var _closing: bool = false
var _previous_window_mode: Window.Mode = Window.MODE_WINDOWED
var persistence = SaveCoordinator.new()
var last_load_result: Dictionary = {}
var _automatic_saves_allowed: bool = true
var _autosave_elapsed: float = 0.0
var _close_dialog: ConfirmationDialog
var _resume_physics_after_close: bool = true

func _ready():
	get_tree().auto_accept_quit = false
	add_child(persistence)
	desktop_shortcuts.close_requested.connect(request_close)
	desktop_shortcuts.save_requested.connect(_save_shortcut)
	desktop_shortcuts.fullscreen_requested.connect(_toggle_fullscreen)
	map.bind_session(session)
	session.local_player_token = PlayerIdentity.load_local()
	camera.origin_shifted.connect(map.renderer.set_origin)
	camera.world_clicked.connect(map.paint_at_world_position)
	Console.toggled.connect(_console_toggled)
	_console_toggled(Console.is_focus)
	session.world_replaced.connect(_world_replaced)
	session.status_changed.connect(Console.write_line)
	session.network.connection_status.connect(Console.write_line)
	$DebugCommands.bind_game(self)
	var mod_error = mod_manager.configure_session(session, mod_roots, Settings.version)
	if mod_error != OK:
		_mods_ready = false
		_automatic_saves_allowed = false
		Console.write_line("Could not load mods: " + mod_manager.last_error)
	if auto_start:
		call_deferred("start_game")

func start_game():
	if _busy or not _mods_ready:
		return
	_busy = true
	if SaveService.exists(Settings.saven_path):
		var result = _apply_loaded(await persistence.load_game(Settings.saven_path, session.content))
		if result != OK:
			Console.write_line("Could not load save; the original was preserved. " + last_load_result.get("message", "Error " + str(result)) + " Use saveas with a new user:// directory to save a fresh world.")
			# Show a fresh world without overwriting a corrupt/unsupported save on exit.
			_automatic_saves_allowed = false
			persistence.block(Settings.saven_path, "The original save could not be loaded and is protected. Use saveas with a new user:// directory.")
			await session.new_world(Settings.map_size, Settings.world_seed)
	else:
		await session.new_world(Settings.map_size, Settings.world_seed)
	_busy = false
	game_ready.emit()

func _world_replaced(world: WorldData):
	camera.configure(world.map_size)
	var start: Array = world.generation_info.get("start", [world.map_size / 2, world.map_size / 2])
	if world.is_ocean():
		start = world.claims.home(session.local_player_id()).get("center", start)
	camera.home_cell = Vector2i(start[0], start[1])
	camera.teleport_to_cell(Vector2i(start[0], start[1]))

func save_game() -> Error:
	# Blocking compatibility API for tools. Keyboard, console, autosave and quit
	# all use the worker API below.
	if not session.is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	session.mod_runtime.synchronize()
	return _saved(persistence.save_blocking(Settings.saven_path, session.world, _camera_state(), session.tick, session.paused, Settings.save_retention), true)

func save_game_async(reason: String = "manual") -> Error:
	if not session.is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	if _closing and reason != "shutdown":
		return ERR_BUSY
	session.mod_runtime.synchronize()
	var result = await persistence.save(Settings.saven_path, session.world, _camera_state(), session.tick, session.paused, Settings.save_retention)
	return _saved(result, reason == "manual")

func save_as(directory: String) -> Error:
	if _closing or _busy or persistence.is_busy():
		return ERR_BUSY
	if not directory.begins_with("user://") or SaveService.exists(directory):
		return ERR_INVALID_PARAMETER
	if not session.is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	session.mod_runtime.synchronize()
	var result = await persistence.save(directory, session.world, _camera_state(), session.tick, session.paused, Settings.save_retention)
	if result.error == OK:
		Settings.saven_path = directory
	return _saved(result, true)

func _camera_state() -> Dictionary:
	var result = {"position": [camera.position.x, camera.position.y], "zoom": [camera.zoom.x, camera.zoom.y]}
	if session.world.is_ocean():
		result.origin = [camera.cell_origin.x, camera.cell_origin.y]
	return result

func _saved(result: Dictionary, manual: bool) -> Error:
	if result.error == OK:
		if manual:
			_automatic_saves_allowed = true
		_autosave_elapsed = 0.0
		game_saved.emit()
		if result.has("warning"):
			Console.write_line(result.warning)
	else:
		save_failed.emit(result)
		if result.error == ERR_ALREADY_IN_USE:
			_automatic_saves_allowed = false
	return result.error

func _process(delta: float) -> void:
	if Settings.autosave_interval_seconds == 0 or not _automatic_saves_allowed or _closing or _busy or not session.world or not session.is_authority() or session.world_origin_remote:
		return
	_autosave_elapsed += delta
	if _autosave_elapsed >= Settings.autosave_interval_seconds and not persistence.is_busy():
		_autosave_elapsed = 0.0
		_autosave()

func _autosave() -> void:
	var error = await save_game_async("autosave")
	if error != OK:
		Console.write_line("Autosave failed: " + persistence.last_result.get("message", str(error)))

func load_game() -> Error:
	if _closing or persistence.is_busy():
		return ERR_BUSY
	if not session.is_authority():
		return ERR_UNAUTHORIZED
	var result = SaveService.load_game(Settings.saven_path, session.content)
	return _apply_loaded(result)

func load_game_async() -> Error:
	if _closing or _busy or persistence.is_busy():
		return ERR_BUSY
	if not session.is_authority():
		return ERR_UNAUTHORIZED
	_busy = true
	var was_processing = session.is_physics_processing()
	session.set_physics_process(false)
	camera.cancel_controls()
	camera.input_enabled = false
	var error = _apply_loaded(await persistence.load_game(Settings.saven_path, session.content))
	_busy = false
	session.set_physics_process(was_processing)
	_console_toggled(Console.is_focus)
	return error

func _apply_loaded(result: Dictionary) -> Error:
	last_load_result = result.duplicate()
	last_load_result.erase("world")
	if result.error != OK:
		return result.error
	# Validation succeeds before any live state is replaced.
	var error = session.replace_world(result.world, result.tick, false, result.paused)
	if error != OK:
		return error
	persistence.adopt_loaded(Settings.saven_path, result)
	_automatic_saves_allowed = not result.get("recovered", false)
	_autosave_elapsed = 0.0
	if result.has("warning"):
		Console.write_line(result.warning)
	if not result.camera.is_empty():
		var origin: Array = result.camera.get("origin", [0, 0])
		camera.restore_view(Vector2(result.camera.position[0], result.camera.position[1]), Vector2(result.camera.zoom[0], result.camera.zoom[1]), Vector2i(origin[0], origin[1]))
	game_loaded.emit()
	return OK

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()

func request_close() -> void:
	if _closing:
		return
	_closing = true
	camera.cancel_controls()
	camera.input_enabled = false
	# Finish an already requested world replacement before taking the final save.
	while _busy:
		await get_tree().process_frame
	_busy = true
	_resume_physics_after_close = session.is_physics_processing()
	session.set_physics_process(false)
	await persistence.wait_idle()
	if Settings.save_before_quit and session and session.world and session.is_authority() and not session.world_origin_remote:
		var error = await save_game_async("shutdown")
		if error != OK:
			_show_close_failure(persistence.last_result)
			return
	get_tree().quit()

func _show_close_failure(result: Dictionary) -> void:
	close_failed.emit(result)
	Console.write_line("The game remains open because the final save failed: " + result.get("message", str(result.error)))
	if not _close_dialog:
		_close_dialog = ConfirmationDialog.new()
		_close_dialog.title = "Could not save the game"
		_close_dialog.ok_button_text = "Retry save"
		_close_dialog.cancel_button_text = "Keep playing"
		_close_dialog.add_button("Quit without saving", true, "discard")
		_close_dialog.confirmed.connect(func(): _resume_after_failed_close(); request_close())
		_close_dialog.canceled.connect(_resume_after_failed_close)
		_close_dialog.custom_action.connect(func(action):
			if action == "discard":
				get_tree().quit())
		add_child(_close_dialog)
	_close_dialog.dialog_text = "Your current world is still in memory.\n" + result.get("message", "Error " + str(result.error)) + "\n\n" + ProjectSettings.globalize_path(Settings.saven_path)
	_close_dialog.popup_centered(Vector2i(600, 220))

func _resume_after_failed_close() -> void:
	_closing = false
	_busy = false
	session.set_physics_process(_resume_physics_after_close)
	_console_toggled(Console.is_focus)

func _save_shortcut() -> void:
	camera.cancel_controls()
	var error = await save_game_async() if not _busy else ERR_BUSY
	Console.write_line("Game saved." if error == OK else "Could not save game. " + persistence.last_result.get("message", "Error " + str(error)))

func _toggle_fullscreen() -> void:
	camera.cancel_controls()
	var window := get_window()
	if window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		window.mode = _previous_window_mode
	else:
		_previous_window_mode = window.mode
		window.mode = Window.MODE_FULLSCREEN

func _console_toggled(open: bool) -> void:
	camera.input_enabled = not open and not _closing
