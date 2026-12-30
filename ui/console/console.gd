extends CanvasLayer

signal toggled(open: bool)
const MAX_HISTORY = 100
const MAX_OUTPUT_LINES = 500
var registry = CommandRegistry.new()
var history: Array[String] = []
var _history_index: int = 0
var _draft: String = ""
var _previous_focus: WeakRef
var is_focus: bool:
	get:
		return panel.visible if is_instance_valid(panel) else false
@onready var panel: PanelContainer = $ConsoleBox
@onready var output: RichTextLabel = $ConsoleBox/Margin/Rows/Output
@onready var input_line: LineEdit = $ConsoleBox/Margin/Rows/Input

func _ready() -> void:
	panel.hide()
	input_line.text_submitted.connect(execute)
	input_line.gui_input.connect(_line_input)
	register_command("help", _help, "Show command usage.", [["command", TYPE_STRING, ""]])
	register_command("commands", _list_commands, "List available commands.")
	register_command("echo", write_line, "Print text (quote text containing spaces).", [["text", TYPE_STRING]])
	register_command("clear", output.clear, "Clear console output.")
	register_command("history", _print_history, "Show command history.")
	register_command("version", func(): write_line(Engine.get_version_info().string), "Show engine version.")
	register_command("fps_max", _fps_limit, "Limit frame rate; zero removes the limit.", [["fps", TYPE_INT]])
	register_command("quit", _quit, "Disconnect and quit the game.")
	write_line("%s | Godot %s" % [ProjectSettings.get_setting("application/config/name"), Engine.get_version_info().string])
	write_line("Type help or commands. Ctrl + backtick toggles this console.")

func register_command(name: StringName, callback: Callable, description: String, arguments: Array = []) -> void:
	registry.register_command(name, callback, description, arguments)

func remove_command(name: StringName) -> void:
	registry.unregister_command(name)

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("console_toggle", false, true) or (is_focus and event.is_action_pressed("ui_cancel", false, true)):
		toggle_console()
		get_viewport().set_input_as_handled()

func toggle_console() -> void:
	panel.visible = not panel.visible
	if panel.visible:
		var previous = get_viewport().gui_get_focus_owner()
		_previous_focus = weakref(previous) if previous else null
		input_line.clear()
		_history_index = history.size()
		input_line.grab_focus()
	else:
		input_line.release_focus()
		var previous = _previous_focus.get_ref() if _previous_focus else null
		if is_instance_valid(previous) and previous.is_visible_in_tree():
			previous.grab_focus()
		_previous_focus = null
	toggled.emit(panel.visible)

func _line_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_focus_next", false, true):
		input_line.text = registry.autocomplete(input_line.text)
	elif event.is_action_pressed("ui_up", false, true):
		if _history_index == history.size():
			_draft = input_line.text
		_history_index = maxi(0, _history_index - 1)
		if not history.is_empty():
			input_line.text = history[_history_index]
	elif event.is_action_pressed("ui_down", false, true):
		_history_index = mini(history.size(), _history_index + 1)
		input_line.text = history[_history_index] if _history_index < history.size() else _draft
	else:
		return
	input_line.caret_column = input_line.text.length()
	input_line.accept_event()

func execute(line: String) -> void:
	if line.strip_edges().is_empty():
		return
	write_line("$ " + line)
	history.append(line)
	if history.size() > MAX_HISTORY:
		history.pop_front()
	_history_index = history.size()
	_draft = ""
	for result in registry.execute_line(line):
		if result.error != OK:
			write_line(result.message)
	input_line.clear()

func write_line(message: Variant = "") -> void:
	output.add_text(str(message) + "\n")
	while output.get_paragraph_count() > MAX_OUTPUT_LINES:
		output.remove_paragraph(0)

func _help(command: String) -> void:
	write_line(registry.usage(command) if not command.is_empty() else "commands lists available commands; help <command> describes arguments. Quote text containing spaces; semicolons separate commands.")

func _list_commands() -> void:
	var names: Array[String] = []
	names.assign(registry.commands.keys())
	names.sort()
	for command in names:
		write_line(registry.usage(command))

func _print_history() -> void:
	for line in history:
		write_line(line)

func _fps_limit(value: int) -> void:
	if value >= 0 and value <= 1000:
		Engine.max_fps = value
	else:
		write_line("Frame limit must be between 0 and 1000.")

func _quit() -> void:
	get_tree().root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
