class_name WorldCamera
extends Camera2D

signal transported(position: Vector2)
signal world_clicked(position: Vector2)
signal origin_shifted(cell_origin: Vector2i)

const MOVE_ACTIONS: Array[StringName] = [&"camera_left", &"camera_right", &"camera_up", &"camera_down"]
const DRAG_STOP_SPEED := 16.0
const TAP_SECONDS := 1.0 / 60.0
# Bound the integration error when panning and changing scale together. Pure
# pan/zoom use their exact solutions; only their combination needs small steps.
const MAX_MOTION_STEP := 1.0 / 120.0

# Speed is measured in viewport pixels so zooming does not change control feel.
@export var movement_pixels_per_second: float = 1200.0
@export var fast_movement_multiplier: float = 1.8
@export var pan_response: float = 54.0
@export var pan_braking_response: float = 76.0
@export var minimum_zoom: float = 0.0001
@export_range(256, WorldGeography.CIRCUMFERENCE) var maximum_view_cells: int = WorldGeography.CIRCUMFERENCE
@export var maximum_zoom: float = 6.0
# Five wheel notches double the size of a painted pixel.
@export var wheel_zoom_ratio: float = pow(2.0, 1.0 / 5.0)
@export var gesture_zoom_sensitivity: float = 0.006
@export var zoom_response: float = 38.0
@export var drag_threshold_pixels: float = 4.0
@export var drag_inertia_friction: float = 9.0
@export var drag_minimum_speed: float = 100.0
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
# All movement, including a released drag, shares viewport-pixel velocity.
var _pan_velocity := Vector2.ZERO
var _pan_acceleration := Vector2.ZERO
var _gliding := false
var _zoom_velocity := 0.0
var _drag_momentum := DragMomentum.new()
var _held_inputs: Dictionary = {}
var _tap_strengths: Dictionary = {}
var _tap_left := 0.0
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
	# A player home or a local landmark can override the default centre.
	home_cell = Vector2i.ONE * (size / 2)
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
	zoom = Vector2.ONE * clampf(zoom.x, zoom_floor(), maximum_zoom)
	target_zoom = zoom
	_zoom_anchor = get_viewport_rect().size * 0.5
	_clamp_position()
	force_update_scroll()

func _process(delta: float) -> void:
	var floor_zoom = zoom_floor()
	if zoom.x < floor_zoom:
		zoom = Vector2.ONE * floor_zoom
		_zoom_velocity = 0.0
	if target_zoom.x < floor_zoom: target_zoom = Vector2.ONE * floor_zoom
	if not _can_control() or _shortcut_modifiers_held or _modifiers_pressed():
		cancel_controls()
	# Discard long suspension/resize gaps instead of jumping across the map.
	var dt := clampf(delta, 0.0, 0.1) if is_finite(delta) else 0.0
	var direction := _movement_vector()
	if _drag_button != MOUSE_BUTTON_NONE:
		direction = Vector2.ZERO
		_tap_strengths.clear()
		_drag_momentum.sample(Vector2.ZERO, Time.get_ticks_usec())
	elif not _tap_strengths.is_empty():
		# A press and release between frames is a small, fixed nudge. Held
		# keys still use the actual frame duration, including at high refresh.
		var tapped := _movement_vector(_tap_strengths.duplicate())
		if tapped != direction:
			var duration := minf(dt, _tap_left)
			_advance_motion(duration, tapped)
			dt -= duration
			_tap_left -= duration
		if tapped == direction or _tap_left <= 0.0:
			_tap_strengths.clear()
	_advance_motion(dt, direction)
	force_update_scroll()

func _advance_motion(dt: float, direction: Vector2) -> void:
	if not direction.is_zero_approx():
		# Keyboard steering inherits a fling's velocity rather than snapping it
		# to zero. Let the shared spring turn it toward the new direction.
		_gliding = false
	var speed := movement_pixels_per_second
	if _shift_held:
		speed *= fast_movement_multiplier
	var desired := direction * speed
	var from_center := _zoom_anchor - get_viewport_rect().size * 0.5
	var moving := not desired.is_zero_approx() or not _pan_velocity.is_zero_approx() or not _pan_acceleration.is_zero_approx()
	var steps := maxi(1, ceili(dt / MAX_MOTION_STEP)) if moving and zoom != target_zoom else 1
	var step := dt / steps
	for _step in range(steps):
		var old_zoom := zoom.x
		_advance_zoom(step)
		# The midpoint scale keeps the same screen speed through a zoom. Anchor
		# correction affects only zoom, so deliberate panning can continue too.
		position += _advance_pan(step, desired) / sqrt(old_zoom * zoom.x)
		position += from_center * (1.0 / old_zoom - 1.0 / zoom.x)
		_clamp_position()

func _advance_pan(dt: float, desired: Vector2) -> Vector2:
	if _gliding:
		return _advance_drag_inertia(dt)
	if desired.is_zero_approx() and _pan_velocity.is_zero_approx() and _pan_acceleration.is_zero_approx():
		return Vector2.ZERO
	var response := maxf(pan_braking_response if desired.is_zero_approx() else pan_response, 0.01)
	var error := _pan_velocity - desired
	var spring := _pan_acceleration + error * response
	var decay := exp(-response * dt)
	# Critically damped velocity: both velocity and acceleration are continuous
	# across key presses, turns and Shift changes, without a second camera lag.
	var displacement := desired * dt + error * ((1.0 - decay) / response)
	displacement += spring * ((1.0 - decay * (1.0 + response * dt)) / (response * response))
	_pan_velocity = desired + (error + spring * dt) * decay
	_pan_acceleration = (_pan_acceleration - spring * (response * dt)) * decay
	if desired.is_zero_approx() and _pan_velocity.length_squared() < 0.0001 and _pan_acceleration.length_squared() < 0.01:
		_stop_pan()
	return displacement

func _advance_zoom(dt: float) -> void:
	if zoom == target_zoom and is_zero_approx(_zoom_velocity):
		return
	var current := log(zoom.x)
	var destination := log(target_zoom.x)
	var response := maxf(zoom_response, 0.01)
	var error := current - destination
	var spring := _zoom_velocity + response * error
	var decay := exp(-response * dt)
	var next := destination + (error + spring * dt) * decay
	_zoom_velocity = (_zoom_velocity - response * spring * dt) * decay
	# Settle the wheel spring once the remaining motion is subpixel even
	# at the far side of the viewport.
	if (destination - current) * (destination - next) <= 0.0 or absf(next - destination) < 0.00005:
		zoom = target_zoom
		_zoom_velocity = 0.0
	else:
		zoom = Vector2.ONE * clampf(exp(next), zoom_floor(), maximum_zoom)

func _stop_pan() -> void:
	_pan_velocity = Vector2.ZERO
	_pan_acceleration = Vector2.ZERO
	_gliding = false

func _stop_zoom() -> void:
	target_zoom = zoom
	_zoom_velocity = 0.0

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
		_stop_pan()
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
			_request_zoom(event.factor, event.position, true)
	elif event is InputEventPanGesture:
		# macOS delivers precise scrolling and its native momentum as pan gestures.
		# Keep zoom in native scroll units; ignore sideways finger drift and don't
		# add a second fling on top of the OS momentum. Shift doesn't change modes.
		if _drag_button == MOUSE_BUTTON_NONE and is_finite(event.delta.y) and not is_zero_approx(event.delta.y):
			_request_zoom(exp(clampf(-event.delta.y * gesture_zoom_sensitivity, -0.45, 0.45)), event.position, true)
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
			_stop_pan()
			# Direct manipulation must not continue a previous zoom ease-out.
			_stop_zoom()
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
			if event.pressed and event.keycode == KEY_P and event.get_modifiers_mask() == 0:
				if _drag_button != MOUSE_BUTTON_NONE: return
				fit_art_pixels()
				get_viewport().set_input_as_handled()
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
	_tap_left = TAP_SECONDS
	_held_inputs[_input_id(event)] = strengths
	return true

func _movement_vector(strengths: Dictionary = {}) -> Vector2:
	for held in _held_inputs.values():
		for action in held:
			strengths[action] = maxf(strengths.get(action, 0.0), held[action])
	return Vector2(strengths.get(&"camera_right", 0.0) - strengths.get(&"camera_left", 0.0),
		strengths.get(&"camera_down", 0.0) - strengths.get(&"camera_up", 0.0)).limit_length(1.0)

# Opt in after a pinch or a window resize. Keep normal gestures continuous.
func fit_art_pixels() -> void:
	var stretch := get_viewport().get_stretch_transform().get_scale().x
	var pitch := stretch / WorldTypes.PIXELS_PER_UNIT
	# At wider scales the renderer samples several art pixels per texel.
	# Select the closest whole magnification with a native source.
	var first := ceilf(maxf(stretch / (FoliageViewport.NATIVE_SPAN_LIMIT + FoliageViewport.NATIVE_VIEW_EPSILON), zoom_floor() * pitch))
	var last := floorf(maximum_zoom * pitch + 0.00001)
	if last < first: return
	var magnification := clampf(roundf(zoom.x * pitch), first, last)
	_stop_zoom()
	_zoom_anchor = get_viewport_rect().get_center()
	target_zoom = Vector2.ONE * minf(maximum_zoom, magnification / pitch)

func _request_zoom(factor: float, anchor: Vector2, direct: bool = false) -> void:
	if not is_finite(factor) or factor <= 0.0 or not anchor.is_finite():
		return
	# A wheel reversal should move back from the visible scale immediately,
	# even if the preceding burst still has several steps left to travel.
	if direct or (factor - 1.0) * (target_zoom.x - zoom.x) < 0.0:
		_stop_zoom()
	var level := target_zoom.x * clampf(factor, 0.25, 4.0)
	# Vector2 stores floats. Preserve exact whole pixels after repeated steps.
	if not direct and is_equal_approx(level, roundf(level)):
		level = roundf(level)
	target_zoom = Vector2.ONE * clampf(level, zoom_floor(), maximum_zoom)
	var size := get_viewport_rect().size
	_zoom_anchor = anchor.clamp(Vector2.ZERO, size)
	if direct:
		# Native gestures already provide a continuous sequence. Apply each
		# ratio at its own contact point, without a second momentum tail.
		position += (_zoom_anchor - size * 0.5) * (1.0 / zoom.x - 1.0 / target_zoom.x)
		zoom = target_zoom
		_clamp_position()
		force_update_scroll()

func _pan_by(screen_delta: Vector2) -> void:
	if not screen_delta.is_finite():
		return
	_stop_pan()
	var previous := position
	var previous_origin: Vector2i = cell_origin
	position += screen_delta / zoom
	_clamp_position()
	var applied := position - previous + Vector2(cell_origin - previous_origin) * WorldTypes.CELL_SIZE
	if world_size == 0:
		var period = float(WorldGeography.CIRCUMFERENCE * WorldTypes.CELL_SIZE)
		applied.x = fposmod(applied.x + period * 0.5, period) - period * 0.5
	_drag_momentum.sample(applied * zoom, Time.get_ticks_usec())
	force_update_scroll()

func _advance_drag_inertia(dt: float) -> Vector2:
	var speed := _pan_velocity.length()
	if speed <= DRAG_STOP_SPEED:
		_stop_pan()
		return Vector2.ZERO
	var friction := maxf(drag_inertia_friction, 0.01)
	# Integrate only up to the stopping threshold, retaining identical travel
	# at different frame rates instead of dropping the final frame's movement.
	var stop_time := log(speed / DRAG_STOP_SPEED) / friction
	var elapsed := minf(dt, stop_time)
	var decay := exp(-friction * elapsed)
	var displacement := _pan_velocity * ((1.0 - decay) / friction)
	_pan_velocity = _pan_velocity * decay if dt < stop_time else Vector2.ZERO
	_gliding = dt < stop_time
	return displacement

func _release_drag(canceled: bool, time_usec: int) -> void:
	var momentum := Vector2.ZERO
	if _dragged and not canceled:
		momentum = _drag_momentum.release_velocity(time_usec, drag_minimum_speed, drag_maximum_speed)
		# A careful placement should stop under the pointer. Blend up to
		# full momentum for a deliberate flick, without a speed discontinuity.
		if drag_minimum_speed > 0.0:
			momentum *= smoothstep(drag_minimum_speed, drag_minimum_speed * 3.0, momentum.length())
	_end_drag()
	if momentum.length() > DRAG_STOP_SPEED:
		_pan_velocity = momentum
		_gliding = true

func _end_drag() -> void:
	_stop_pan()
	_drag_momentum.clear()
	if _drag_button != MOUSE_BUTTON_NONE:
		_drag_button = MOUSE_BUTTON_NONE
		_dragged = false
		_drag_distance = Vector2.ZERO
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)

func cancel_controls() -> void:
	_held_inputs.clear()
	_tap_strengths.clear()
	_shift_held = false
	_stop_zoom()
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
	zoom = Vector2.ONE * clampf(saved_zoom.x, zoom_floor(), maximum_zoom)
	target_zoom = zoom
	_clamp_position()
	reset_smoothing()
	force_update_scroll()

func _clamp_position() -> void:
	if world_size == 0:
		var previous_origin: Vector2i = cell_origin
		var cell = cell_origin + Vector2i((position / WorldTypes.CELL_SIZE).floor())
		var wrapped = WorldGeography.wrap_x(cell.x)
		if wrapped != cell.x:
			cell_origin.x += wrapped-cell.x
		# Clamp the floating position itself. Subtracting whole cells at the
		# poles let a held drag repeatedly travel through the last cell.
		var north := float(-WorldGeography.HALF_HEIGHT - cell_origin.y) * WorldTypes.CELL_SIZE
		var south := float(WorldGeography.HALF_HEIGHT - 1 - cell_origin.y) * WorldTypes.CELL_SIZE
		if position.y < north or position.y > south:
			position.y = clampf(position.y, north, south)
			_pan_velocity.y = 0.0
			_pan_acceleration.y = 0.0
		# Keep both the 2D camera and the spatial presentation near zero. Absolute
		# cells stay integral; only a small residual is ever stored in Vector2.
		if maxf(absf(position.x), absf(position.y)) > 4096.0:
			var shift = Vector2i(floori(position.x / 2048.0), floori(position.y / 2048.0)) * 256
			cell_origin += shift
			var pixels = Vector2(shift) * WorldTypes.CELL_SIZE
			position -= pixels
			_press_world_position -= pixels
		if previous_origin != cell_origin:
			origin_shifted.emit(cell_origin)
		return
	var half_view := get_viewport_rect().size * 0.5 / zoom
	var extent := Vector2.ONE * world_size * WorldTypes.CELL_SIZE * 0.5
	var movement_limit := (extent - half_view).max(Vector2.ZERO)
	var unclamped := position
	position = position.clamp(-movement_limit, movement_limit)
	if position.x != unclamped.x:
		_pan_velocity.x = 0.0
		_pan_acceleration.x = 0.0
	if position.y != unclamped.y:
		_pan_velocity.y = 0.0
		_pan_acceleration.y = 0.0

func teleport_to_cell(cell: Vector2i) -> void:
	cancel_controls()
	if world_size == 0:
		cell = WorldGeography.canonical(cell)
		cell_origin = WorldData.chunk_at(cell) * WorldTypes.CHUNK_SIZE
		origin_shifted.emit(cell_origin)
	position = Vector2(cell - cell_origin) * WorldTypes.CELL_SIZE - offset
	_clamp_position()
	reset_smoothing()
	force_update_scroll()
	transported.emit(position)

func center_on_world() -> void:
	teleport_to_cell(home_cell)

func focus_cell() -> Vector2i:
	return cell_origin + Vector2i(((position + offset) / WorldTypes.CELL_SIZE).floor())

func zoom_floor() -> float:
	# Limit world coverage rather than relying on a particular window size.
	var screen = get_viewport_rect().size
	return maxf(minimum_zoom, maxf(screen.x, screen.y) / (maximum_view_cells * WorldTypes.CELL_SIZE))
