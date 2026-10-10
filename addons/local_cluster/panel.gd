@tool
extends VBoxContainer

signal command(operation: String)
signal options_changed

var status_label: Label
var notice_label: Label
var service_tree: Tree
var log_source: OptionButton
var log_view: TextEdit
var hosts: SpinBox
var workers: SpinBox
var port: SpinBox
var tls: CheckBox
var use_local: CheckBox
var python: LineEdit
var map_label: Label
var seed: SpinBox
var remove_dialog: ConfirmationDialog
var _buttons: Dictionary = {}
var _last_services = ""
var _last_logs = ""

func _init():
	name = "LocalCluster"
	custom_minimum_size = Vector2(620, 280)
	status_label = Label.new()
	status_label.text = "Local Cluster"
	status_label.clip_text = true
	add_child(status_label)
	var buttons = HFlowContainer.new()
	add_child(buttons)
	for entry in [["run", "Run Client"], ["start", "Start Servers"], ["stop", "Stop Servers"], ["add_client", "Add Test Client"], ["stop_clients", "Stop Test Clients"], ["build", "Build Native"], ["folder", "Open Logs"]]:
		var button = Button.new()
		button.text = entry[1]
		button.pressed.connect(func(): command.emit(entry[0]))
		buttons.add_child(button)
		_buttons[entry[0]] = button
	_buttons.run.tooltip_text = "Start servers, wait for readiness, then run Player 1 through Godot's debugger."
	_buttons.stop.tooltip_text = "Stop this editor's clients and backend. Keep the database for next time."
	_buttons.add_client.tooltip_text = "Open another game window with its own persistent test identity and island."
	var settings_row = HBoxContainer.new()
	add_child(settings_row)
	hosts = _number(settings_row, "Hosts", 1, 32, 3)
	workers = _number(settings_row, "Workers / host", 1, 64, 2)
	port = _number(settings_row, "Port", 1024, 65535, 24567)
	tls = CheckBox.new()
	tls.text = "TLS"
	tls.button_pressed = true
	tls.toggled.connect(func(_value): options_changed.emit())
	settings_row.add_child(tls)
	use_local = CheckBox.new()
	use_local.text = "Use local servers for Play"
	use_local.button_pressed = true
	use_local.tooltip_text = "When the cluster is ready, Play Project / F5 connects Player 1 to it. Disable to use your normal connection settings."
	use_local.toggled.connect(func(_value): options_changed.emit())
	settings_row.add_child(use_local)
	var python_row = HBoxContainer.new()
	add_child(python_row)
	_label(python_row, "Python")
	python = LineEdit.new()
	python.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	python.tooltip_text = "Python 3 executable. Homebrew is detected even when Godot was opened from Finder or Steam."
	python.text_changed.connect(func(_value): options_changed.emit())
	python_row.add_child(python)
	var map_row = HFlowContainer.new()
	add_child(map_row)
	map_label = Label.new()
	map_label.text = "Map · No saved map"
	map_row.add_child(map_label)
	seed = _number(map_row, "Seed", 0, 2147483647, 12345)
	seed.tooltip_text = "Seed for the next map. Remove the saved map to choose another seed."
	for entry in [["random_seed", "Random Seed"], ["map_folder", "Open Map Folder"], ["remove_map", "Remove Map…"]]:
		var button = Button.new()
		button.text = entry[1]
		map_row.add_child(button)
		_buttons[entry[0]] = button
	_buttons.random_seed.pressed.connect(func(): seed.value = randi_range(0, 2147483647))
	_buttons.map_folder.pressed.connect(func(): command.emit("map_folder"))
	_buttons.remove_map.tooltip_text = "Stop servers and the client first. Removes the saved world, including all islands, claims and changes."
	_buttons.remove_map.pressed.connect(func(): remove_dialog.popup_centered(Vector2i(440, 0)))
	remove_dialog = ConfirmationDialog.new()
	remove_dialog.title = "Remove local map?"
	remove_dialog.dialog_text = "Permanently remove this editor's saved map, including all island claims, entities and terrain changes?\n\nPlayer identities and logs are kept. Run again to create a fresh map."
	remove_dialog.ok_button_text = "Remove Map"
	remove_dialog.confirmed.connect(func(): command.emit("remove_map"))
	add_child(remove_dialog)
	notice_label = Label.new()
	notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice_label.text = "Stop the debugger client freely; local servers keep running between plays."
	add_child(notice_label)
	var split = HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	service_tree = Tree.new()
	service_tree.custom_minimum_size = Vector2(300, 160)
	service_tree.columns = 3
	service_tree.column_titles_visible = true
	service_tree.hide_root = true
	for index in range(3):
		service_tree.set_column_title(index, ["Service", "Status", "PID"][index])
	service_tree.set_column_expand(2, false)
	service_tree.set_column_custom_minimum_width(2, 65)
	split.add_child(service_tree)
	var logs = VBoxContainer.new()
	logs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(logs)
	log_source = OptionButton.new()
	log_source.add_item("Launcher")
	logs.add_child(log_source)
	log_view = TextEdit.new()
	log_view.editable = false
	log_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_view.custom_minimum_size.y = 160
	logs.add_child(log_view)

func _label(parent: Node, text: String):
	var label = Label.new()
	label.text = text
	parent.add_child(label)

func _number(parent: Node, title: String, minimum: int, maximum: int, value: int) -> SpinBox:
	_label(parent, title)
	var number = SpinBox.new()
	number.min_value = minimum
	number.max_value = maximum
	number.value = value
	number.value_changed.connect(func(_value): options_changed.emit())
	parent.add_child(number)
	return number

func options() -> Dictionary:
	return {"hosts": int(hosts.value), "workers": int(workers.value), "port": int(port.value), "seed": int(seed.value), "tls": tls.button_pressed, "local": use_local.button_pressed, "python": python.text.strip_edges()}

func configure(value: Dictionary):
	hosts.value = value.get("hosts", 3)
	workers.value = value.get("workers", 2)
	port.value = value.get("port", 24567)
	seed.value = value.get("seed", 12345)
	tls.button_pressed = value.get("tls", true)
	use_local.button_pressed = value.get("local", true)
	python.text = value.get("python", "")

func apply_scale(scale: float):
	custom_minimum_size = Vector2(620, 280) * scale
	service_tree.custom_minimum_size = Vector2(320, 160) * scale
	service_tree.set_column_custom_minimum_width(2, int(70 * scale))
	log_view.custom_minimum_size.y = 160 * scale

func update_status(value: Dictionary, busy: bool, playing: bool):
	var phase: String = value.get("phase", "stopped")
	var detail = str(value.get("detail", ""))
	status_label.text = phase.capitalize() + " · " + detail.get_slice("\n", 0).left(240)
	status_label.tooltip_text = detail.left(4096)
	status_label.modulate = Color(1.0, 0.55, 0.48) if phase == "failed" else Color(0.65, 0.90, 0.70) if phase == "ready" else Color.WHITE
	notice_label.text = value.get("notice", "")
	if notice_label.text.is_empty():
		notice_label.text = "Player 1 uses Godot's debugger. Servers remain running when the client stops."
	_buttons.run.disabled = phase in ["building", "stopping", "removing"] or playing
	_buttons.start.disabled = busy
	_buttons.stop.text = "Cancel Build" if phase == "building" else "Stop Servers"
	_buttons.stop.disabled = not busy or phase in ["stopping", "removing"]
	_buttons.add_client.disabled = phase != "ready"
	_buttons.stop_clients.disabled = phase != "ready" or value.get("clients", []).is_empty()
	_buttons.build.disabled = busy or playing
	for number in [hosts, workers, port]:
		number.editable = not busy
	tls.disabled = busy
	python.editable = not busy
	var map: Dictionary = value.get("map", {})
	var saved: bool = map.get("exists", false)
	map_label.text = "Map · Saved ocean" if saved else "Map · No saved map"
	map_label.tooltip_text = map.get("directory", "")
	if saved and map.has("seed"):
		seed.set_value_no_signal(map.seed)
	seed.editable = not busy and not saved
	_buttons.random_seed.disabled = not seed.editable
	_buttons.remove_map.disabled = not saved or busy or playing
	var services = JSON.stringify(value.get("services", []))
	if services != _last_services:
		_last_services = services
		service_tree.clear()
		var tree_root = service_tree.create_item()
		for service in value.get("services", []):
			var item = service_tree.create_item(tree_root)
			item.set_text(0, service.name)
			item.set_text(1, service.state)
			item.set_text(2, str(int(service.pid)) if service.pid else "—")
	var sources: Array = value.get("logs", {"Launcher": ""}).keys()
	var logs = JSON.stringify(sources)
	if logs != _last_logs:
		_last_logs = logs
		var selected = selected_log()
		log_source.clear()
		for source in sources:
			log_source.add_item(source)
			if source == selected:
				log_source.select(log_source.item_count - 1)

func selected_log() -> String:
	return log_source.get_item_text(log_source.selected) if log_source.selected >= 0 else "Launcher"

func show_log(text: String):
	if log_view.text != text:
		var at_bottom = log_view.scroll_vertical >= log_view.get_line_count() - 12
		var previous_scroll = log_view.scroll_vertical
		log_view.text = text
		log_view.scroll_vertical = log_view.get_line_count() if at_bottom else previous_scroll
