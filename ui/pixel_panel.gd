extends CanvasLayer

const IslandSound = preload("res://game_world/audio/island_sound.gd")
const PIXEL = preload("res://fonts/pixel_font.tres")
const INK := Color("10212b")
const PAPER := Color("ffebbc")
const GOLD := Color("f6b554")
const AQUA := Color("9bc9c0")
const TEAL := Color("305162")

func _box(fill: Color, border := Color.TRANSPARENT, thickness := 0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.set_border_width_all(thickness)
	box.border_color = border
	box.anti_aliasing = false
	return box

func _button(parent: Node, button: Button, title: String, action: Callable) -> void:
	button.text = title
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = 38
	button.add_theme_stylebox_override("normal", _box(TEAL))
	button.add_theme_stylebox_override("pressed", _box(INK))
	button.add_theme_stylebox_override("hover", _box(Color("3f6673")))
	button.add_theme_stylebox_override("focus", _box(Color.TRANSPARENT, GOLD, 2))
	button.add_theme_color_override("font_color", PAPER)
	button.pressed.connect(action)
	parent.add_child(button)

func _label(parent: Node, title: String, width: int) -> Label:
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = width
	label.add_theme_color_override("font_color", PAPER)
	parent.add_child(label)
	return label

func _knob(slider: HSlider) -> void:
	for icon in ["grabber", "grabber_highlight"]:
		var knob := GradientTexture2D.new()
		knob.width = 12
		knob.height = 18
		knob.gradient = Gradient.new()
		var color := GOLD if icon == "grabber" else PAPER
		knob.gradient.colors = PackedColorArray([color, color])
		slider.add_theme_icon_override(icon, knob)

func _card(padding: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	panel.theme = Theme.new()
	panel.theme.default_font = PIXEL
	panel.theme.default_font_size = 26
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var box := _box(Color("1d3545"), INK, 4)
	box.shadow_color = Color(0.02, 0.05, 0.09, 0.45)
	box.shadow_offset = Vector2(0, 6)
	box.set_content_margin_all(padding)
	panel.add_theme_stylebox_override("panel", box)
	return panel
