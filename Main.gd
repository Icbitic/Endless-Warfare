extends Node

signal game_ready
@export var auto_start = true
@onready var session: GameSession = $Session
@onready var map = $World/Map
@onready var camera: WorldCamera = $Camera2D
@onready var desktop_shortcuts: DesktopShortcuts = $DesktopShortcuts
var _closing = false
var _previous_window_mode = Window.MODE_WINDOWED

func _ready():
	get_tree().auto_accept_quit = false
	desktop_shortcuts.close_requested.connect(request_close)
	desktop_shortcuts.save_requested.connect(func(): Console.write_line("The server saves each accepted change automatically."))
	desktop_shortcuts.fullscreen_requested.connect(_toggle_fullscreen)
	map.bind_session(session)
	$SkyMenu.bind(map.renderer, $Sound, camera)
	$SoundMenu.bind($Sound)
	$SoundMenu.visibility_changed.connect(_update_camera_input)
	session.local_player_token = PlayerIdentity.load_local(PlayerIdentity.profile_from_args(OS.get_cmdline_user_args()))
	camera.origin_shifted.connect(map.renderer.set_origin)
	# A teleport cuts straight to a new climate. Pans and origin shifts
	# still blend weather normally as the camera crosses the map.
	camera.transported.connect(map.renderer.environment.invalidate.unbind(1))
	camera.world_clicked.connect(map.paint_at_world_position)
	Console.toggled.connect(_console_toggled)
	_console_toggled(Console.is_focus)
	session.world_replaced.connect(_world_replaced)
	session.status_changed.connect(Console.write_line)
	$DebugCommands.bind_game(self)
	if auto_start:
		call_deferred("start_game")

func start_game():
	$Sound.bind(map.renderer, session)
	var address: String = Settings.server_address
	var port: int = Settings.server_port
	var args = OS.get_cmdline_user_args()
	var index = args.find("--connect")
	if index >= 0 and index + 1 < args.size():
		var endpoint = args[index + 1].rsplit(":", true, 1)
		if endpoint.size() == 2 and endpoint[1].is_valid_int():
			address = endpoint[0]
			port = int(endpoint[1])
	var secure = Settings.server_tls or "--tls" in args
	var ca_file: String = Settings.server_ca
	var ca_index = args.find("--tls-ca")
	if ca_index >= 0 and ca_index + 1 < args.size():
		ca_file = args[ca_index + 1]
		secure = true
	session.connect_to_server(address, port, secure, ca_file)

func _world_replaced(world: WorldData):
	$SkyMenu.close()
	camera.configure(world.map_size)
	var start: Array = session.home.get("center", world.generation_info.get("start", [0, 0]))
	camera.home_cell = Vector2i(start[0], start[1])
	camera.teleport_to_cell(camera.home_cell)
	game_ready.emit()

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()

func request_close():
	if _closing:
		return
	_closing = true
	$SkyMenu.close()
	camera.cancel_controls()
	camera.input_enabled = false
	session.network.disconnect_game()
	await $Sound.shutdown()
	get_tree().quit()

func _toggle_fullscreen():
	camera.cancel_controls()
	var window = get_window()
	if window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		window.mode = _previous_window_mode
	else:
		_previous_window_mode = window.mode
		window.mode = Window.MODE_FULLSCREEN

func _console_toggled(open: bool):
	if open:
		$SoundMenu.close()
		$SkyMenu.close()
	_update_camera_input()

func _update_camera_input():
	camera.input_enabled = not _closing and not Console.is_focus and not $SoundMenu.visible

func _unhandled_key_input(event: InputEvent):
	if not event is InputEventKey or not event.pressed or event.echo or Console.is_focus: return
	if $SkyMenu.visible and event.is_action_pressed("ui_cancel"):
		$SkyMenu.close()
	elif event.keycode == KEY_L and event.get_modifiers_mask() == 0:
		if $SkyMenu.visible:
			$SkyMenu.close()
		elif camera.input_enabled and session.world and session.world.climate_enabled and not get_viewport().gui_get_focus_owner():
			$SkyMenu.open()
		else:
			return
	elif event.keycode == KEY_M and event.get_modifiers_mask() == 0 and not $SkyMenu.visible:
		if $SoundMenu.visible:
			$SoundMenu.close()
		elif camera.input_enabled and session.world and not get_viewport().gui_get_focus_owner():
			$SoundMenu.open()
		else:
			return
	elif $SoundMenu.visible and event.is_action_pressed("ui_cancel"):
		$SoundMenu.close()
	else:
		return
	get_viewport().set_input_as_handled()
