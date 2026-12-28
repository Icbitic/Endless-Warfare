extends "res://ui/pixel_panel.gd"

var _sound: IslandSound
var _track := Label.new()
var _mute := Button.new()
var _first: HSlider
var _dirty := false

func _slider(parent: Node, key: String) -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 36
	parent.add_child(row)
	var label := _label(row, key, 92)
	var slider := HSlider.new()
	slider.name = key
	slider.accessibility_name = key
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.step = 1
	slider.value = _sound.levels[key]
	slider.scrollable = false
	slider.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for style in ["slider", "grabber_area", "grabber_area_highlight"]:
		var bar := _box(INK if style == "slider" else AQUA)
		bar.set_content_margin_all(3.0)
		slider.add_theme_stylebox_override(style, bar)
	_knob(slider)
	row.add_child(slider)
	var amount := _label(row, str(int(slider.value)), 46)
	amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	amount.add_theme_color_override("font_color", AQUA)
	slider.focus_entered.connect(func(): label.add_theme_color_override("font_color", GOLD))
	slider.focus_exited.connect(func(): label.add_theme_color_override("font_color", PAPER))
	slider.value_changed.connect(func(value: float):
		_sound.levels[key] = int(value)
		amount.text = str(int(value))
		_dirty = true
		if key == "Effects": _sound.play_effect("tick")
	)
	if not _first: _first = slider

func bind(sound: IslandSound) -> void:
	_sound = sound
	layer = 8
	hide()
	set_process(false)
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.035, 0.08, 0.12, 0.32)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	backdrop.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			backdrop.accept_event()
			close()
	)
	var panel := _card(24)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	backdrop.add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	panel.add_child(rows)
	var header := HBoxContainer.new()
	rows.add_child(header)
	var title := _label(header, "Sound", 0)
	title.add_theme_font_size_override("font_size", 36)
	_track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_track.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_track.add_theme_color_override("font_color", AQUA)
	header.add_child(_track)
	for key in sound.levels: _slider(rows, key)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	rows.add_child(actions)
	_button(actions, _mute, "Mute all", _toggle_mute)
	_button(actions, Button.new(), "Done", close)
	rows.custom_minimum_size.x = 330

func open() -> void:
	_sound.play_effect("select")
	show()
	_first.grab_focus()
	_sync()
	set_process(true)

func close() -> void:
	if not visible: return
	hide()
	set_process(false)
	_sound.play_effect("close")
	_save()

func _toggle_mute() -> void:
	_sound.muted = not _sound.muted
	_sound.play_effect("select")
	_dirty = true
	_sync()

func _sync() -> void:
	_mute.text = "Unmute" if _sound.muted else "Mute all"
	if _sound.muted:
		_track.text = "Muted"
	elif _sound.levels.Music == 0:
		_track.text = "Music off"
	elif _sound.now_playing.is_empty():
		_track.text = "Between songs"
	else:
		_track.text = _sound.now_playing

func _process(_delta: float) -> void:
	_sync()

func _save() -> void:
	if _dirty:
		_sound.save_preferences()
		_dirty = false

func _exit_tree() -> void:
	_save()
