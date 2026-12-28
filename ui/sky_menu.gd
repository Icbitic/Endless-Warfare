extends "res://ui/pixel_panel.gd"

# A temporary client-side view. The calendar, chosen weather and play
# speed here never change the server clock or write a preference.
const VillageView = preload("res://game_world/map/village_view.gd")
const SEASONS = ["Spring","Summer","Autumn","Winter"]
const WEATHER = {"auto":"Auto", "clear":"Clear", "cloudy":"Cloud", "light_rain":"Drizzle",
	"rain":"Rain", "snowy":"Snow", "foggy":"Mist"}
const YEAR = WorldGeography.YEAR_DAYS
const PREVIEW_SECONDS = 72.0
const VISIT_HINT = "Visit Mill Court at night, then compare the light in five regions."

var _renderer: WorldRenderer
var _sound: IslandSound
var _card_view: PanelContainer
var _time := HSlider.new()
var _clock: Label
var _play := Button.new()
var _village := Button.new()
var _places: PanelContainer
var _stops: Array[Button] = []
var _visit: VillageView
var _island_sky: Dictionary
var _sky := GradientTexture2D.new()
var _seasons: Array[Button] = []
var _modes: Dictionary[String, Button] = {}
var _playing := false
var _prior: Dictionary
var _last_band := Vector2i(9999,9999)
var _last_minute := -1

func bind(renderer: WorldRenderer, sound: IslandSound, camera: WorldCamera) -> void:
	_renderer = renderer
	_sound = sound
	_visit = VillageView.new(renderer,camera)
	renderer.add_child(_visit)
	_visit.entered.connect(_on_arrival)
	layer = 7
	hide()
	set_process(false)
	set_process_input(false)
	_card_view = _card(15)
	_card_view.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_card_view.offset_top = -22
	_card_view.offset_bottom = -22
	_card_view.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_card_view.mouse_force_pass_scroll_events = false
	add_child(_card_view)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation",10)
	_card_view.add_child(rows)
	var top := _row(rows,12)
	_label(top,"Local",0).add_theme_color_override("font_color", AQUA)
	_clock = _label(top, "", 62)
	_clock.add_theme_color_override("font_color",GOLD)
	_clock.add_theme_font_size_override("font_size",30)
	_time.accessibility_name = "Local solar time"
	_time.min_value = 0
	_time.max_value = 1439
	_time.step = 1
	_time.scrollable = false
	_time.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_time.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_time.custom_minimum_size.x = 189
	_time.add_theme_stylebox_override("focus",_box(Color.TRANSPARENT,PAPER,1))
	_knob(_time)
	_sky.width = 96
	_sky.height = 1
	var strip := StyleBoxTexture.new()
	strip.texture = _sky
	strip.set_content_margin_all(5)
	_time.add_theme_stylebox_override("slider",strip)
	for style in ["grabber_area","grabber_area_highlight"]:
		_time.add_theme_stylebox_override(style,StyleBoxEmpty.new())
	_time.value_changed.connect(_seek)
	top.add_child(_time)
	_button(top,_play,"Play day",_toggle_play)
	_play.custom_minimum_size.x = 100
	_play.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_button(top,_village,"Village",_toggle_village)
	_village.toggle_mode = true
	_village.tooltip_text = VISIT_HINT
	_village.custom_minimum_size.x = 109
	_village.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var done := Button.new()
	_button(top,done,"Back to live",close)
	done.custom_minimum_size.x = 126
	done.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var lower := _row(rows,16)
	var seasons := _row(lower,3)
	for i in SEASONS.size():
		_seasons.append(_choice(seasons,SEASONS[i],_choose_season.bind(i)))
	var weather := _row(lower,3)
	for key in WEATHER:
		_modes[key] = _choice(weather, WEATHER[key],_choose_weather.bind(key))

	_places = _card(8)
	_places.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_places.offset_top = 16
	_places.offset_bottom = 16
	_places.mouse_force_pass_scroll_events = false
	add_child(_places)
	var stops := GridContainer.new()
	stops.columns = 5
	stops.add_theme_constant_override("h_separation", 3)
	stops.add_theme_constant_override("v_separation", 3)
	_places.add_child(stops)
	for i in VillageView.PLACES.size():
		var place: Dictionary = VillageView.PLACES[i]
		var stop := _choice(stops, place.name, _choose_place.bind(i))
		stop.tooltip_text = "%s  %d°N" % [place.region, place.latitude]
		_stops.append(stop)
	_places.hide()

func _row(parent: Node, gap: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation",gap)
	parent.add_child(row)
	return row

func _choice(parent: Node, title: String, action: Callable) -> Button:
	var b := Button.new()
	_button(parent,b,title,action)
	b.toggle_mode = true
	b.add_theme_font_size_override("font_size",24)
	b.add_theme_stylebox_override("pressed",_box(AQUA))
	b.add_theme_stylebox_override("hover_pressed",_box(PAPER))
	b.add_theme_color_override("font_pressed_color",INK)
	b.add_theme_color_override("font_hover_pressed_color",INK)
	b.custom_minimum_size = Vector2(PIXEL.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,24).x + 19,34)
	return b


func open() -> void:
	if visible or not _renderer.world or not _renderer.world.climate_enabled: return
	var env: WorldClimateController = _renderer.environment
	if not env.enabled: return
	_prior = _snapshot()
	if env.fixed_days < 0.0:
		env.fixed_days = WorldGeography.clock_days()
	_sync()
	show()
	set_process(true)
	set_process_input(true)
	_sound.play_effect("select")

func close() -> void:
	if not visible: return
	hide()
	set_process(false)
	set_process_input(false)
	_playing = false
	_play.text = "Play day"
	_leave_village(false)
	_restore(_prior)
	_prior.clear()
	_sound.play_effect("close")

func _snapshot() -> Dictionary:
	var env: WorldClimateController = _renderer.environment
	return {"days":env.fixed_days, "auto":env.automatic_weather, "mode":_renderer.weather.mode,
		"preset":_renderer.weather_preset, "target":_renderer.weather.target_values()}

func _restore(state: Dictionary) -> void:
	var env: WorldClimateController = _renderer.environment
	env.fixed_days = state.days
	_renderer.weather_preset = state.preset
	_renderer.set_automatic_weather(state.auto)
	if not state.auto:
		_renderer.weather.blend_to(state.mode, state.target, 0.0)
	env.invalidate()

func _toggle_village() -> void:
	_sound.play_effect("select")
	_village.release_focus()
	if _village.button_pressed:
		_village.text = "Cancel"
		_village.tooltip_text = "Cancel this visit."
		_visit.enter()
	else:
		_leave_village()
		_sync()

func _choose_place(index: int) -> void:
	_show_place(index)
	if index != _visit.current: _sound.play_effect("select")
	_visit.enter(index)

func _show_place(index: int) -> void:
	for i in _stops.size():
		_stops[i].set_pressed_no_signal(i == index)

func _on_arrival(success: bool) -> void:
	if not success:
		if _visit.current >= 0:
			_show_place(_visit.current)
		else:
			_leave_village()
			_village.disabled = true
			_village.tooltip_text = "Mill Court is unavailable in this build."
		return
	_show_place(_visit.current)
	_places.show()
	if not _island_sky.is_empty():
		_sync()
		return
	_island_sky = _snapshot()
	_village.text = "My island"
	_village.tooltip_text = "Return to the same spot on your island."
	_renderer.set_weather("clear",0.0)
	_renderer.environment.fixed_days = 52.0
	_seek(22 * 60)

func _leave_village(restore_sky: bool = true) -> void:
	_places.hide()
	_visit.leave()
	_village.set_pressed_no_signal(false)
	_village.text = "Village"
	_village.tooltip_text = VISIT_HINT
	if restore_sky and not _island_sky.is_empty(): _restore(_island_sky)
	_island_sky.clear()

func _input(event: InputEvent) -> void:
	# Drag straight off the panel to explore. Leave input over controls to
	# Godot so keyboard focus, the slider and camera never fight for a key.
	if event is InputEventMouseButton and event.pressed:
		if _card_view.get_global_rect().has_point(event.position): return
		if _places.visible and _places.get_global_rect().has_point(event.position): return
		var focused := get_viewport().gui_get_focus_owner()
		if focused and is_ancestor_of(focused): focused.release_focus()

func _cell() -> Vector2i:
	return _renderer.view_center_cell() + _renderer.world.climate_offset

func _seek(minutes: float) -> void:
	var env: WorldClimateController = _renderer.environment
	var offset := WorldGeography.longitude(_cell().x) / 360.0
	env.fixed_days = floorf(env.fixed_days + offset) + minutes / 1440.0 - offset
	if env.fixed_days < 0.0: env.fixed_days += YEAR
	if _playing: _toggle_play()
	_sync()

func _choose_season(index: int) -> void:
	var env: WorldClimateController = _renderer.environment
	var quarter := posmod(index + (2 if _cell().y > 0 else 0), 4)
	# Start just after the solstice/equinox to allow for thermal lag.
	# Change by whole days so the local time stays put.
	env.fixed_days = floorf(env.fixed_days / YEAR) * YEAR + quarter * YEAR / 4.0 + 4.0 + fposmod(env.fixed_days, 1.0)
	env.invalidate()
	_sound.play_effect("select")
	_sync()

func _choose_weather(key: String) -> void:
	if key == "auto": _renderer.set_automatic_weather()
	else: _renderer.set_weather(key, 0.7)
	_sound.play_effect("select")
	_sync()

func _toggle_play() -> void:
	_playing = not _playing
	_play.text = "Pause" if _playing else "Play day"
	_sound.play_effect("tick")

func _process(delta: float) -> void:
	if _playing: _renderer.environment.fixed_days += minf(delta, 0.1) / PREVIEW_SECONDS
	_sync()

func _sync() -> void:
	var env: WorldClimateController = _renderer.environment
	var cell := _cell()
	var offset := WorldGeography.longitude(cell.x) / 360.0
	var local: float = env.fixed_days + offset
	var minute := floori(fposmod(local, 1.0) * 1440.0 + 0.000001) % 1440
	if minute != _last_minute:
		_clock.text = "%02d:%02d" % [floori(minute / 60.0), minute % 60]
		_time.set_value_no_signal(minute)
		_last_minute = minute
	var season := posmod(roundi((env.fixed_days - 4.0) * 4.0 / YEAR) + (2 if cell.y > 0 else 0), 4)
	for i in _seasons.size():
		_seasons[i].set_pressed_no_signal(i == season)
	var selected: String = "auto" if env.automatic_weather else _renderer.weather.mode
	for key in _modes:
		_modes[key].set_pressed_no_signal(key == selected)
	var band := Vector2i(floori(local), roundi(WorldGeography.latitude(cell.y)))
	if band != _last_band:
		_last_band = band
		_draw_sky(cell, floorf(local) - offset)

func _draw_sky(cell: Vector2i, midnight: float) -> void:
	# The slider shows hours of actual sun here, including polar day/night.
	var swatches := Gradient.new()
	swatches.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	swatches.remove_point(1)
	for i in _sky.width:
		var t := float(i) / _sky.width
		var degrees: float = WorldGeography.solar(Vector2(cell), midnight + t).elevation
		var colour := Color("59629b").lerp(Color("f69676"), smoothstep(-10.0, -0.2, degrees))
		colour = colour.lerp(Color("ffe29a"), smoothstep(0.0, 7.0, degrees))
		colour = colour.lerp(Color("89ced0"), smoothstep(7.0, 24.0, degrees))
		if i == 0: swatches.set_color(0, colour)
		else: swatches.add_point(t, colour)
	_sky.gradient = swatches