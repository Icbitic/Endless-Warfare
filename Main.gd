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
	session.local_player_token = PlayerIdentity.load_local(PlayerIdentity.profile_from_args(OS.get_cmdline_user_args()))
	camera.origin_shifted.connect(map.renderer.set_origin)
	camera.world_clicked.connect(map.paint_at_world_position)
	Console.toggled.connect(_console_toggled)
	_console_toggled(Console.is_focus)
	session.world_replaced.connect(_world_replaced)
	session.status_changed.connect(Console.write_line)
	$DebugCommands.bind_game(self)
	if auto_start:
		call_deferred("start_game")

func start_game():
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
	camera.cancel_controls()
	camera.input_enabled = false
	session.network.disconnect_game()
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
	camera.input_enabled = not open and not _closing
