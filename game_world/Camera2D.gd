class_name WorldCamera
extends Camera2D

signal transported(position: Vector2)
signal world_clicked(position: Vector2)
signal origin_shifted(cell_origin: Vector2i)

const MOVE_ACTIONS: Array[StringName] = [&"camera_left", &"camera_right", &"camera_up", &"camera_down"]
const DRAG_STOP_SPEED := 8.0

# Speed is measured in viewport pixels so zooming does not change control feel.
@export var movement_pixels_per_second: float = 1200.0
@export var fast_movement_multiplier: float = 1.8
@export var acceleration: float = 18.0
@export var braking: float = 24.0
@export var minimum_zoom: float = 1.0
@export var maximum_zoom: float = 6.0
@export var wheel_zoom_ratio: float = 1.15
@export var gesture_zoom_sensitivity: float = 0.006
@export var zoom_response: float = 18.0
@export var drag_threshold_pixels: float = 6.0
@export var drag_inertia_friction: float = 8.0
@export var drag_minimum_speed: float = 40.0
@export var drag_maximum_speed: float = 2400.0

var world_size: int = 256
var cell_origin = Vector2i.ZERO
var home_cell = Vector2i.ZERO
var input_enabled: bool = true:
	set(value):
		input_enabled = value
		if not value:
			cancel_controls()
var target_zoom: Vector2 = Vector2(2, 2)
var _velocity := Vector2.ZERO
var _inertia_velocity := Vector2.ZERO
var _drag_momentum := DragMomentum.new()
var _held_inputs: Dictionary = {}
var _tap_strengths: Dictionary = {}
var _window_focused := true
var _shortcut_modifiers_held := false
var _shift_held := false
var _drag_button: MouseButton = MOUSE_BUTTON_NONE
var _dragged := false
var _drag_distance := Vector2.ZERO
var _drag_previous_position := Vector2.ZERO
var _press_world_position := Vector2.ZERO
var _zoom_anchor := Vector2.ZERO

func _ready() -> void:
	process_priority = -10
	get_window().focus_exited.connect(_on_focus_exited)
	get_window().focus_entered.connect(_on_focus_entered)
	get_window().mouse_exited.connect(_end_drag)
	configure(world_size)

func configure(size: int) -> void:
	cancel_controls()
	world_size = size
	cell_origin = Vector2i.ZERO
	origin_shifted.emit(cell_origin)
	offset = Vector2.ONE * size * WorldTypes.CELL_SIZE * 0.5
	# Saved positions remain relative to the world center. Native limits are
	# applied before this offset, so bound the final view explicitly instead.
	limit_enabled = false
	# Integrate motion once: a second Camera2D smoothing pass would delay drags
	# and move the world point underneath cursor-anchored zoom.
	position_smoothing_enabled = false
	position = Vector2.ZERO
	zoom = Vector2.ONE * clampf(zoom.x, minimum_zoom, maximum_zoom)
	target_zoom = zoom
	_zoom_anchor = get_viewport_rect().size * 0.5
	_clamp_position()
	force_update_scroll()

func _process(delta: float) -> void:
	if not _can_control() or _shortcut_modifiers_held or _modifiers_pressed():
		cancel_controls()
	# Discard long suspension/resize gaps instead of jumping across the map.
	var dt := clampf(delta, 0.0, 0.1)
	var direction := _movement_vector() if _can_control() else Vector2.ZERO
	if _drag_button != MOUSE_BUTTON_NONE:
		direction = Vector2.ZERO
		_drag_momentum.sample(Vector2.ZERO, Time.get_ticks_usec())
	elif not direction.is_zero_approx():
		_inertia_velocity = Vector2.ZERO
	var speed := movement_pixels_per_second / zoom.x
	if _shift_held:
		speed *= fast_movement_multiplier
	var desired := direction * speed
	var response := maxf(acceleration if not direction.is_zero_approx() else braking, 0.01)
	var decay := exp(-response * dt)
	# Exact integration of exponential velocity avoids frame-rate-dependent
	# acceleration and gives a short, predictable ease-out on key release.
	position += desired * dt + (_velocity - desired) * (1.0 - decay) / response
	_velocity = desired + (_velocity - desired) * decay
	if _velocity.length_squared() < 0.01:
		_velocity = Vector2.ZERO
	_advance_drag_inertia(dt)
	var old_zoom := zoom
	zoom = zoom.lerp(target_zoom, 1.0 - exp(-zoom_response * dt))
	if absf(zoom.x - target_zoom.x) < 0.0001:
		zoom = target_zoom
	var from_center := _zoom_anchor - get_viewport_rect().size * 0.5
	position += from_center / old_zoom - from_center / zoom
	_clamp_position()
	force_update_scroll()

func _can_control() -> bool:
	return input_enabled and _window_focused and get_viewport().gui_get_focus_owner() == null

func _modifiers_pressed() -> bool:
	return Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_ALT)

func _event_has_shortcut_modifier(event: InputEvent) -> bool:
	return event is InputEventWithModifiers and (event.meta_pressed or event.ctrl_pressed or event.alt_pressed)

func _input(event: InputEvent) -> void:
	# Releases must be observed even when a Control consumes the event. Presses
	# only become camera controls after GUI/desktop shortcuts have had their turn.
	if event is InputEventWithModifiers:
		_shortcut_modifiers_held = _event_has_shortcut_modifier(event)
		_shift_held = event.shift_pressed
	if event is InputEventKey:
		if event.keycode in [KEY_META, KEY_CTRL, KEY_ALT] and event.pressed:
			_shortcut_modifiers_held = true
		if event.keycode == KEY_SHIFT:
			_shift_held = event.pressed
		if not event.pressed:
			_held_inputs.erase(_input_id(event))
	elif event is InputEventJoypadMotion or event.is_released():
		_held_inputs.erase(_input_id(event))
	if not _can_control() or _shortcut_modifiers_held:
		cancel_controls()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		# A new grab stops a glide even if the GUI consumes the press afterward.
		_inertia_velocity = Vector2.ZERO
	if _drag_button != MOUSE_BUTTON_NONE:
		if event is InputEventMouseMotion:
			if not event.position.is_finite():
				return
			# Follow the grabbed point, including native events with zero relative
			# deltas. Observe explicit button releases in _input rather than relying
			# on a motion event's button mask (which synthesized events may omit).
			var movement: Vector2 = event.position - _drag_previous_position
			_drag_previous_position = event.position
			if _dragged:
				_pan_by(-movement)
			else:
				_drag_distance += movement
				if _drag_distance.length() >= drag_threshold_pixels:
					_dragged = true
					_pan_by(-_drag_distance)
					Input.set_default_cursor_shape(Input.CURSOR_DRAG)
				else:
					_drag_momentum.sample(Vector2.ZERO, Time.get_ticks_usec())
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.button_index == _drag_button and not event.pressed:
			var clicked: bool = _drag_button == MOUSE_BUTTON_LEFT and not _dragged and not event.canceled
			var clicked_position := _press_world_position
			_release_drag(event.canceled, Time.get_ticks_usec())
			get_viewport().set_input_as_handled()
			if clicked:
				world_clicked.emit(clicked_position)

func _unhandled_input(event: InputEvent) -> void:
	if not _can_control() or _event_has_shortcut_modifier(event) or _modifiers_pressed():
		return
	if event is InputEventMagnifyGesture:
		if _drag_button == MOUSE_BUTTON_NONE:
			_request_zoom(event.factor, event.position)
	elif event is InputEventPanGesture:
		# macOS delivers precise scrolling and its native momentum as pan gestures.
		# Keep zoom in native scroll units; ignore sideways finger drift and don't
		# add a second fling on top of the OS momentum. Shift doesn't change modes.
		if _drag_button == MOUSE_BUTTON_NONE and is_finite(event.delta.y) and not is_zero_approx(event.delta.y):
			_request_zoom(exp(clampf(-event.delta.y * gesture_zoom_sensitivity, -0.45, 0.45)), event.position)
	elif event is InputEventMouseButton:
		if not event.pressed:
			return
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			if _drag_button != MOUSE_BUTTON_NONE:
				return
			_drag_button = event.button_index
			_dragged = _drag_button == MOUSE_BUTTON_MIDDLE
			_drag_distance = Vector2.ZERO
			_drag_previous_position = event.position
			_drag_momentum.begin(Time.get_ticks_usec())
			_press_world_position = get_viewport().get_canvas_transform().affine_inverse() * event.position
			_velocity = Vector2.ZERO
			# Direct manipulation must not continue a previous zoom ease-out.
			target_zoom = zoom
			if _dragged:
				Input.set_default_cursor_shape(Input.CURSOR_DRAG)
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
			if not is_finite(event.factor) or event.factor <= 0.0:
				return
			if _drag_button == MOUSE_BUTTON_NONE and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				var amount := minf(event.factor, 8.0)
				_request_zoom(pow(wheel_zoom_ratio, amount if event.button_index == MOUSE_BUTTON_WHEEL_UP else -amount), event.position)
		else:
			return
	else:
		# Shift speeds up movement and supplies '+' on common keyboard layouts.
		# Other modifiers never reach this branch, including Cmd+W/A/S/D.
		var plain := event
		if event is InputEventKey:
			if event.echo:
				return
			plain = event.duplicate()
			plain.shift_pressed = false
		if plain.is_action_pressed(&"camera_center", false, true):
			center_on_world()
		elif plain.is_action_pressed(&"zoom_in", false, true):
			_request_zoom(wheel_zoom_ratio, get_viewport_rect().size * 0.5)
		elif plain.is_action_pressed(&"zoom_out", false, true):
			_request_zoom(1.0 / wheel_zoom_ratio, get_viewport_rect().size * 0.5)
		elif not _accept_movement(plain):
			return
	get_viewport().set_input_as_handled()

func _input_id(event: InputEvent) -> String:
	if event is InputEventKey:
		return "key:%s:%s" % [event.device, event.physical_keycode if event.physical_keycode != 0 else event.keycode]
	if event is InputEventJoypadButton:
		return "button:%s:%s" % [event.device, event.button_index]
	if event is InputEventJoypadMotion:
		return "axis:%s:%s" % [event.device, event.axis]
	if event is InputEventAction:
		return "action:" + event.action
	return ""

func _accept_movement(event: InputEvent) -> bool:
	var strengths := {}
	for action in MOVE_ACTIONS:
		if event.is_action(action, true):
			var strength := event.get_action_strength(action, true)
			strengths[action] = strength
			_tap_strengths[action] = maxf(_tap_strengths.get(action, 0.0), strength)
	if strengths.is_empty():
		return false
	_inertia_velocity = Vector2.ZERO
	_held_inputs[_input_id(event)] = strengths
	return true

func _movement_vector() -> Vector2:
	var strengths := _tap_strengths.duplicate()
	_tap_strengths.clear()
	for held in _held_inputs.values():
		for action in held:
			strengths[action] = maxf(strengths.get(action, 0.0), held[action])
	return Vector2(strengths.get(&"camera_right", 0.0) - strengths.get(&"camera_left", 0.0),
		strengths.get(&"camera_down", 0.0) - strengths.get(&"camera_up", 0.0)).limit_length(1.0)

func _request_zoom(factor: float, anchor: Vector2) -> void:
	if not is_finite(factor) or factor <= 0.0 or not anchor.is_finite():
		return
	_inertia_velocity = Vector2.ZERO
	target_zoom = Vector2.ONE * clampf(target_zoom.x * clampf(factor, 0.25, 4.0), minimum_zoom, maximum_zoom)
	_zoom_anchor = anchor.clamp(Vector2.ZERO, get_viewport_rect().size)

func _pan_by(screen_delta: Vector2) -> void:
	if not screen_delta.is_finite():
		return
	_velocity = Vector2.ZERO
	var previous := position
	position += screen_delta / zoom
	_clamp_position()
	_drag_momentum.sample((position - previous) * zoom, Time.get_ticks_usec())
	force_update_scroll()

func _advance_drag_inertia(dt: float) -> void:
	var speed := _inertia_velocity.length()
	if speed <= DRAG_STOP_SPEED:
		_inertia_velocity = Vector2.ZERO
		return
	var friction := maxf(drag_inertia_friction, 0.01)
	# Integrate only up to the stopping threshold, retaining identical travel
	# at different frame rates instead of dropping the final frame's movement.
	var stop_time := log(speed / DRAG_STOP_SPEED) / friction
	var elapsed := minf(dt, stop_time)
	var decay := exp(-friction * elapsed)
	position += _inertia_velocity * ((1.0 - decay) / friction) / zoom
	_inertia_velocity = _inertia_velocity * decay if dt < stop_time else Vector2.ZERO

func _release_drag(canceled: bool, time_usec: int) -> void:
	var momentum := Vector2.ZERO
	if _dragged and not canceled:
		momentum = _drag_momentum.release_velocity(time_usec, drag_minimum_speed, drag_maximum_speed)
	_end_drag()
	_inertia_velocity = momentum

func _end_drag() -> void:
	_inertia_velocity = Vector2.ZERO
	_drag_momentum.clear()
	if _drag_button != MOUSE_BUTTON_NONE:
		_drag_button = MOUSE_BUTTON_NONE
		_dragged = false
		_drag_distance = Vector2.ZERO
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)

func cancel_controls() -> void:
	_held_inputs.clear()
	_tap_strengths.clear()
	_velocity = Vector2.ZERO
	_shift_held = false
	target_zoom = zoom
	_end_drag()

func _on_focus_exited() -> void:
	_window_focused = false
	_shortcut_modifiers_held = false
	cancel_controls()

func _on_focus_entered() -> void:
	_window_focused = true
	# Require a new press after switching back instead of reviving stale keys.
	cancel_controls()

func restore_view(saved_position: Vector2, saved_zoom: Vector2, saved_origin: Vector2i = Vector2i.ZERO) -> void:
	cancel_controls()
	cell_origin = saved_origin if world_size == 0 else Vector2i.ZERO
	origin_shifted.emit(cell_origin)
	position = saved_position
	zoom = Vector2.ONE * clampf(saved_zoom.x, minimum_zoom, maximum_zoom)
	target_zoom = zoom
	_clamp_position()
	reset_smoothing()
	force_update_scroll()

func _clamp_position() -> void:
	if world_size == 0:
		var cell = cell_origin + Vector2i((position / WorldTypes.CELL_SIZE).floor())
		var half = Vector2i((get_viewport_rect().size * 0.5 / zoom / WorldTypes.CELL_SIZE).ceil())
		var bounded = cell.clamp(Vector2i.ONE * -WorldTypes.OCEAN_COORD_LIMIT + half, Vector2i.ONE * WorldTypes.OCEAN_COORD_LIMIT - half)
		if bounded != cell:
			position += Vector2(bounded - cell) * WorldTypes.CELL_SIZE
			_velocity = Vector2.ZERO
			_inertia_velocity = Vector2.ZERO
		# Keep both the 2D camera and the spatial presentation near zero. Absolute
		# cells stay integral; only a small residual is ever stored in Vector2.
		if maxf(absf(position.x), absf(position.y)) > 4096.0:
			var shift = Vector2i(floori(position.x / 2048.0), floori(position.y / 2048.0)) * 256
			cell_origin += shift
			var pixels = Vector2(shift) * WorldTypes.CELL_SIZE
			position -= pixels
			_press_world_position -= pixels
			origin_shifted.emit(cell_origin)
		return
	var half_view := get_viewport_rect().size * 0.5 / zoom
	var extent := Vector2.ONE * world_size * WorldTypes.CELL_SIZE * 0.5
	var movement_limit := (extent - half_view).max(Vector2.ZERO)
	var unclamped := position
	position = position.clamp(-movement_limit, movement_limit)
	if position.x != unclamped.x:
		_velocity.x = 0.0
		_inertia_velocity.x = 0.0
	if position.y != unclamped.y:
		_velocity.y = 0.0
		_inertia_velocity.y = 0.0

func teleport_to_cell(cell: Vector2i) -> void:
	cancel_controls()
	if world_size == 0:
		cell = cell.clamp(Vector2i.ONE * -WorldTypes.OCEAN_COORD_LIMIT, Vector2i.ONE * WorldTypes.OCEAN_COORD_LIMIT)
		cell_origin = WorldData.chunk_at(cell) * WorldTypes.CHUNK_SIZE
		origin_shifted.emit(cell_origin)
	position = Vector2(cell - cell_origin) * WorldTypes.CELL_SIZE - offset
	_clamp_position()
	reset_smoothing()
	force_update_scroll()
	transported.emit(position)

func center_on_world() -> void:
	teleport_to_cell(home_cell if world_size == 0 else Vector2i.ONE * (world_size / 2))

func focus_cell() -> Vector2i:
	return cell_origin + Vector2i(((position + offset) / WorldTypes.CELL_SIZE).floor())
