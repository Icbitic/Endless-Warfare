class_name WorldCamera
extends Camera2D

signal transported(position: Vector2)
@export var movement_cells_per_second: float = 150.0
@export var minimum_zoom: float = 2.0
@export var maximum_zoom: float = 4.0
@export var zoom_step: float = 0.4
var world_size: int = 256
var input_enabled: bool = true
var target_zoom: Vector2 = Vector2(2, 2)

func _ready() -> void:
	process_priority = -10
	configure(world_size)

func configure(size: int) -> void:
	world_size = size
	offset = Vector2.ONE * size * WorldTypes.CELL_SIZE * 0.5
	# Saved positions remain relative to the world center. Bound the final view
	# explicitly; native Camera2D limits are applied before the center offset.
	limit_enabled = false
	position = Vector2.ZERO
	zoom = Vector2.ONE * clampf(zoom.x, minimum_zoom, maximum_zoom)
	target_zoom = zoom
	force_update_scroll()

func _process(delta: float) -> void:
	if input_enabled:
		var movement = Vector2(
			_strength(&"camera_right") - _strength(&"camera_left"),
			_strength(&"camera_down") - _strength(&"camera_up")
		).limit_length(1.0)
		position += movement * movement_cells_per_second * WorldTypes.CELL_SIZE * delta
	zoom = zoom.lerp(target_zoom, 1.0 - exp(-20.0 * delta))
	_clamp_position()
	force_update_scroll()

func _strength(action: StringName) -> float:
	# Preserve press/release pairs delivered within one frame, as well as holds.
	return maxf(Input.get_action_strength(action), float(Input.is_action_just_pressed(action)))

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event.is_action_pressed("zoom_in"):
		target_zoom = Vector2.ONE * clampf(target_zoom.x + zoom_step, minimum_zoom, maximum_zoom)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("zoom_out"):
		target_zoom = Vector2.ONE * clampf(target_zoom.x - zoom_step, minimum_zoom, maximum_zoom)
		get_viewport().set_input_as_handled()

func restore_view(saved_position: Vector2, saved_zoom: Vector2) -> void:
	position = saved_position
	zoom = Vector2.ONE * clampf(saved_zoom.x, minimum_zoom, maximum_zoom)
	target_zoom = zoom
	_clamp_position()
	reset_smoothing()
	force_update_scroll()

func _clamp_position() -> void:
	var half_view = get_viewport_rect().size * 0.5 / zoom
	var extent = Vector2.ONE * world_size * WorldTypes.CELL_SIZE * 0.5
	var movement_limit = (extent - half_view).max(Vector2.ZERO)
	position = position.clamp(-movement_limit, movement_limit)

func teleport_to_cell(cell: Vector2i) -> void:
	position = Vector2(cell) * WorldTypes.CELL_SIZE - offset
	_clamp_position()
	reset_smoothing()
	force_update_scroll()
	transported.emit(position)

func center_on_world() -> void:
	teleport_to_cell(Vector2i.ONE * (world_size / 2))
