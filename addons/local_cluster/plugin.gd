@tool
extends EditorPlugin

const Controller = preload("controller.gd")
const ClusterPanel = preload("panel.gd")
const LaunchArguments = preload("launch_arguments.gd")
var controller: Controller
var panel: ClusterPanel
var toolbar_button: Button
var _pending_client = false
var _elapsed = 0.0

func _enter_tree():
	controller = Controller.new()
	panel = ClusterPanel.new()
	var settings = EditorInterface.get_editor_settings()
	var options: Dictionary = settings.get_project_metadata("local_cluster", "options", {})
	if str(options.get("python", "")).is_empty():
		options.python = Controller.default_python()
	panel.configure(options)
	panel.apply_scale(EditorInterface.get_editor_scale())
	panel.command.connect(_command)
	panel.options_changed.connect(_save_options)
	add_control_to_bottom_panel(panel, "Local Cluster")
	toolbar_button = Button.new()
	toolbar_button.text = "Local Play"
	toolbar_button.icon = EditorInterface.get_editor_theme().get_icon("Play", "EditorIcons")
	toolbar_button.tooltip_text = "Start the local cluster and run a client through Godot's debugger."
	toolbar_button.pressed.connect(_command.bind("run"))
	add_control_to_container(CONTAINER_TOOLBAR, toolbar_button)
	add_tool_menu_item("Local Cluster", _show_panel)
	set_process(true)

func _exit_tree():
	set_process(false)
	_save_options()
	controller.dispose()
	remove_tool_menu_item("Local Cluster")
	remove_control_from_container(CONTAINER_TOOLBAR, toolbar_button)
	toolbar_button.queue_free()
	remove_control_from_bottom_panel(panel)
	panel.queue_free()

func _save_options():
	if is_instance_valid(panel):
		EditorInterface.get_editor_settings().set_project_metadata("local_cluster", "options", panel.options())

func _show_panel():
	panel.apply_scale(EditorInterface.get_editor_scale())
	make_bottom_panel_item_visible(panel)

func _command(operation: String):
	_show_panel()
	match operation:
		"run":
			panel.use_local.button_pressed = true
			_pending_client = true
			if not controller.busy():
				if not controller.start("cluster", panel.options()):
					_pending_client = false
		"start":
			controller.start("cluster", panel.options())
		"stop":
			_pending_client = false
			if panel.use_local.button_pressed and EditorInterface.is_playing_scene():
				EditorInterface.stop_playing_scene()
			controller.stop()
		"add_client", "stop_clients":
			if controller.ready():
				controller.send(operation)
		"build":
			if not EditorInterface.is_playing_scene():
				controller.start("build", panel.options())
		"remove_map":
			_pending_client = false
			if not EditorInterface.is_playing_scene():
				controller.start("remove_map", panel.options())
		"map_folder":
			DirAccess.make_dir_recursive_absolute(controller.map_directory)
			OS.shell_open(controller.map_directory)
		"folder":
			var directory: String = controller.session_directory
			if directory.is_empty():
				directory = ProjectSettings.globalize_path("res://.cluster/editor")
			DirAccess.make_dir_recursive_absolute(directory)
			OS.shell_open(directory)

func _process(delta: float):
	_elapsed += delta
	if _elapsed < 0.25:
		return
	_elapsed = 0.0
	controller.poll()
	if _pending_client:
		if controller.ready():
			_pending_client = false
			EditorInterface.play_main_scene()
		elif not controller.busy():
			_pending_client = false
	panel.update_status(controller.snapshot, controller.busy(), EditorInterface.is_playing_scene())
	toolbar_button.disabled = EditorInterface.is_playing_scene() or controller.snapshot.get("phase") in ["building", "stopping", "removing"]
	if panel.is_visible_in_tree():
		panel.show_log(controller.read_log(panel.selected_log()))

func _build() -> bool:
	return controller.snapshot.get("phase") not in ["building", "removing"]

func _run_scene(scene: String, args: PackedStringArray) -> PackedStringArray:
	if not panel.use_local.button_pressed or not controller.ready():
		return args
	if scene not in ["res://Bootstrap.tscn", "res://Main.tscn"] or "--server-config" in args:
		return args
	var result = LaunchArguments.for_client(args, PackedStringArray(controller.snapshot.client_args), "editor-player-1")
	if "--log-file" not in result:
		result.insert(0, controller.session_directory.path_join("player-1-engine.log"))
		result.insert(0, "--log-file")
	return result
