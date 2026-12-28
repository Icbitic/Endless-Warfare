class_name DragMomentum
extends RefCounted

# Keep only recent, actually applied movement in viewport pixels. Sampling
# stationary frames and release makes holding the map still stop a fling.
const WINDOW_USEC := 80000
const MINIMUM_SPAN_USEC := 8000
const MAX_SAMPLES := 64

var _times: Array[int] = []
var _positions: Array[Vector2] = []
var _displacement := Vector2.ZERO

func clear() -> void:
	_times.clear()
	_positions.clear()
	_displacement = Vector2.ZERO

func begin(time_usec: int) -> void:
	clear()
	_times.append(time_usec)
	_positions.append(Vector2.ZERO)

func sample(delta: Vector2, time_usec: int) -> void:
	if _times.is_empty() or not delta.is_finite() or time_usec < _times.back():
		return
	_displacement += delta
	if time_usec == _times.back():
		_positions[-1] = _displacement
	else:
		_times.append(time_usec)
		_positions.append(_displacement)
	# Retain one sample before the window so its boundary can be interpolated.
	while _times.size() > 2 and _times[1] <= time_usec - WINDOW_USEC:
		_times.pop_front()
		_positions.pop_front()
	while _times.size() > MAX_SAMPLES:
		_times.pop_front()
		_positions.pop_front()

func release_velocity(time_usec: int, minimum_speed: float, maximum_speed: float) -> Vector2:
	sample(Vector2.ZERO, time_usec)
	if _times.size() < 2 or time_usec < _times.back():
		return Vector2.ZERO
	var start_usec := maxi(_times.front(), time_usec - WINDOW_USEC)
	var start: Vector2 = _positions.front()
	if start_usec > _times.front():
		var fraction := float(start_usec - _times[0]) / float(_times[1] - _times[0])
		start = start.lerp(_positions[1], fraction)
	# A flick back across the last few pixels can oppose a longer drag.
	# Measure from that turn, ignoring small pointer tremors at release.
	for i in range(_positions.size() - 2, 0, -1):
		var tail: Vector2 = _positions.back() - _positions[i]
		if tail.length_squared() >= 16.0 and tail.dot(_positions[i] - _positions[i - 1]) < 0.0:
			start = _positions[i]
			start_usec = _times[i]
			break
	var span := time_usec - start_usec
	if span < MINIMUM_SPAN_USEC:
		return Vector2.ZERO
	var velocity: Vector2 = (_positions.back() - start) * (1000000.0 / span)
	if velocity.length() < maxf(minimum_speed, 0.0):
		return Vector2.ZERO
	return velocity.limit_length(maxf(maximum_speed, 0.0))
