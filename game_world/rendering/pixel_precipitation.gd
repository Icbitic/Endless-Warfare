extends Node3D

# One bounded instance batch per precipitation kind. Rain and snow share this
# owner and shader, the native world depth buffer and no per-particle CPU tick.
const RAIN_TILE = 32
const SNOW_TILE = 96
const MAX_DROPS = 8192
const OVERSCAN = 100.0
var material: ShaderMaterial
var _view: MultiMeshInstance3D
var _bounds = Rect2i()
var _amount = 0.0
var _distance_fade = -1.0
var _snow = false
var _tile = RAIN_TILE
var _per_tile = 1

func _init(snowing: bool = false) -> void:
	_snow = snowing
	_tile = SNOW_TILE if snowing else RAIN_TILE
	_per_tile = 12 if snowing else 1

func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/pixel_precipitation.gdshader")
	material.set_shader_parameter("precipitation_snow",_snow)
	material.set_shader_parameter("drops_per_tile",_per_tile)
	material.set_shader_parameter("art_pixel_size",1.0 / WorldTypes.PIXELS_PER_UNIT)
	_view = MultiMeshInstance3D.new()
	_view.material_override = material
	_view.layers = WaterReflectionPass.WORLD_LAYER
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_view)
	visible = false

func set_amount(value: float) -> void:
	var amount = clampf(value,0.0,1.0)
	if amount == _amount: return
	_amount = amount
	material.set_shader_parameter("precipitation_amount",_amount)
	if _amount <= 0.00001: visible = false

func is_active() -> bool:
	return _amount > 0.00001

func sync(rect: Rect2, cell_origin: Vector2i, offset: Vector2, active: bool) -> void:
	# Subpixel particles add clutter at map scales; surface weather persists.
	# Budget for a partial tile at either end, independent of the camera
	# phase. Square and portrait views fade out before the batch can overflow.
	var tiles = (rect.size + Vector2.ONE * (2.0 * OVERSCAN)) / _tile + Vector2(2.0,2.0)
	var load_ratio = tiles.x * tiles.y * _per_tile / MAX_DROPS
	var distance_fade = 1.0 - smoothstep(1600.0,2680.0,maxf(rect.size.x,rect.size.y))
	distance_fade *= 1.0 - smoothstep(0.75, 1.0, load_ratio)
	visible = active and _amount > 0.00001 and distance_fade > 0.0 and rect.has_area()
	if not visible: return
	if distance_fade != _distance_fade:
		_distance_fade = distance_fade
		material.set_shader_parameter("distance_fade",distance_fade)
	# Split the signed origin before converting to floats. Only positions
	# inside the view need sub-cell precision, even far out on the ocean.
	var span = _tile / WorldTypes.CELL_SIZE
	var inset = Vector2(cell_origin % span) * WorldTypes.CELL_SIZE
	var area = Rect2(rect.position + inset, rect.size).grow(OVERSCAN)
	var first = Vector2i((area.position / _tile).floor())
	var last = Vector2i((area.end / _tile).floor())
	var bounds = Rect2i(cell_origin / span + first, last - first + Vector2i.ONE)
	var count = bounds.get_area() * _per_tile
	if count > MAX_DROPS:
		visible = false
		return
	if _bounds != bounds:
		if not _view.multimesh: _create_batch()
		_bounds = bounds
		material.set_shader_parameter("drop_grid", Vector4i(bounds.position.x, bounds.position.y, bounds.size.x, _tile))
		_view.multimesh.visible_instance_count = count
		_view.multimesh.custom_aabb = AABB(Vector3(-32,-4,-100), Vector3(
			bounds.size.x * _tile + 64, 150, bounds.size.y * _tile * FoliageChunkBuilder.GROUND_SCALE + 200))
	var local = Vector2(first) * _tile - inset - offset
	var next = Vector3(local.x,0.0,local.y * FoliageChunkBuilder.GROUND_SCALE)
	if position != next: position = next

func _create_batch() -> void:
	# The vertex shader places the quads by world tile and instance ID.
	# Panning and zooming only change the grid and the visible range.
	var batch = MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = QuadMesh.new()
	batch.instance_count = MAX_DROPS
	var transforms = PackedFloat32Array()
	transforms.resize(MAX_DROPS * 12)
	for i in range(0, transforms.size(), 12):
		transforms[i] = 1.0
		transforms[i + 5] = 1.0
		transforms[i + 10] = 1.0
	batch.buffer = transforms
	_view.multimesh = batch

func instance_count() -> int:
	return _view.multimesh.visible_instance_count if _view and _view.multimesh and visible else 0
