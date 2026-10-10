class_name CloudLayer
extends Node3D

# A few sky fields repeat three shared cloud families. Each field has one batch
# per family, never a node per cloud. Motion is entirely GPU presentation.
const BASE_PERIOD = 2048
const BASE_SCALE = 96.0
const SPACING = 256
var fields: Dictionary[Vector2i, Node3D] = {}
var material: ShaderMaterial
var instances: Array[MultiMesh] = []
var _last_fields = Rect2i()
var _enabled = true
var _lighting = true
var _altitude = 2048.0 * FoliageChunkBuilder.HEIGHT_SCALE
var _scale = 1536.0
var _seed = 0
var _bound = false
var _sun_slope = Vector2(-0.7, -0.8)
var _render_origin = Vector2.ZERO

func period() -> float:
	# Scale spacing with body size to retain long sunny intervals. The small
	# settings are also useful for close-up receiver regression fixtures.
	return BASE_PERIOD * _scale / BASE_SCALE

func cast_height() -> float:
	return _altitude + _scale * 0.2 * FoliageChunkBuilder.HEIGHT_SCALE

func _update_bounds() -> void:
	var radius = _scale * 2.0
	for batch in instances:
		batch.custom_aabb = AABB(Vector3(-radius, _altitude - _scale * 0.15, -radius * FoliageChunkBuilder.GROUND_SCALE),
			Vector3(period() + radius * 2.0, _scale * 0.5 * FoliageChunkBuilder.HEIGHT_SCALE, (period() + radius * 2.0) * FoliageChunkBuilder.GROUND_SCALE))

func _field_position(key: Vector2i) -> Vector3:
	var local = Vector2(key) * period() - _render_origin
	return Vector3(local.x, 0.0, local.y * FoliageChunkBuilder.GROUND_SCALE)

func set_render_origin(value: Vector2) -> void:
	if value == _render_origin:
		return
	_render_origin = value
	for key in fields:
		fields[key].position = _field_position(key)

func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/cloud_caster.gdshader")

func bind_seed(seed_value: int) -> void:
	_seed = seed_value
	_bound = true
	clear()
	var field_scale = _scale / BASE_SCALE
	material.set_shader_parameter("cloud_period", period())
	var buffers: Array[PackedFloat32Array] = []
	for family in range(CloudMeshBuilder.FAMILIES):
		buffers.append(PackedFloat32Array())
	var band_phase = float(FoliageChunkBuilder._hash(0, 0, seed_value ^ 0x42414e44) & 65535) / 65535.0 * TAU
	for y in range(BASE_PERIOD / SPACING):
		for x in range(BASE_PERIOD / SPACING):
			var key = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x434c4f55)
			var variety = float(key & 65535) / 65535.0
			var scatter = float(FoliageChunkBuilder._hash(x, y, seed_value ^ 0x534b59) & 65535) / 65535.0
			# Correlated sky cover creates loose groups and sunny openings. A
			# periodic planning field meets exactly across every repeated sky tile.
			var weather = _weather(Vector2(x, y) / 2.0, seed_value)
			var chance = lerpf(scatter, weather, 0.60)
			var px = (x + 0.5) * SPACING + (float((key >> 16) & 31) / 31.0 - 0.5) * 112.0
			var py = (y + 0.5) * SPACING + (float((key >> 21) & 31) / 31.0 - 0.5) * 96.0 + sin(x * TAU / (BASE_PERIOD / SPACING) + band_phase) * 28.0
			var body_size = lerpf(0.55, 1.35, variety * variety)
			var scale_value = Vector3(104 * body_size, (26 + variety * 12) * FoliageChunkBuilder.HEIGHT_SCALE, (82 + scatter * 30) * body_size * FoliageChunkBuilder.GROUND_SCALE)
			var family = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x46414d49) % CloudMeshBuilder.FAMILIES
			FoliageChunkBuilder._append_instance(buffers[family], Vector3(px * field_scale, 0, py * field_scale * FoliageChunkBuilder.GROUND_SCALE), scale_value, Vector4(px * field_scale, py * field_scale, variety, chance))
	for family in range(CloudMeshBuilder.FAMILIES):
		var batch = MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_custom_data = true
		batch.mesh = CloudMeshBuilder.make_mesh(family)
		batch.instance_count = buffers[family].size() / FoliageChunkBuilder.INSTANCE_FLOATS
		batch.buffer = buffers[family]
		instances.append(batch)
	_update_bounds()

static func _weather(point: Vector2, seed_value: int) -> float:
	var cell = Vector2i(point.floor())
	var blend = point - Vector2(cell)
	blend = blend * blend * (Vector2.ONE * 3.0 - blend * 2.0)
	var values = PackedFloat32Array()
	for corner in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		var address: Vector2i = cell + corner
		var weather_period = BASE_PERIOD / SPACING / 2
		var wrapped = Vector2i(posmod(address.x, weather_period), posmod(address.y, weather_period))
		values.append(float(FoliageChunkBuilder._hash(wrapped.x, wrapped.y, seed_value ^ 0x57454154) & 65535) / 65535.0)
	return lerpf(lerpf(values[0], values[1], blend.x), lerpf(values[2], values[3], blend.x), blend.y)

func set_parameter(key: String, value: Variant) -> void:
	if key in ["animation_time", "environmental_animation", "cloud_coverage", "cloud_scale", "cloud_speed", "cloud_direction", "cloud_altitude"] and material:
		material.set_shader_parameter(key, value)
	if key == "cloud_shadows":
		_enabled = value
	elif key == "foliage_lighting":
		_lighting = value
	elif key == "cloud_altitude":
		_altitude = value
		_update_bounds()
	elif key == "cloud_scale" and _scale != value:
		_scale = value
		if _bound:
			bind_seed(_seed)
	elif key == "cloud_sun_slope":
		_sun_slope = value
	for field in fields.values():
		field.visible = _enabled and _lighting

func sync_region(rect: Rect2) -> void:
	if instances.is_empty():
		return
	# Include clouds whose bodies are outside the view but whose shadows enter
	# it. Sky geometry streams independently of terrain chunks or simulation.
	var margin = _scale * (2.0 + FoliageChunkBuilder.HEIGHT_SCALE * 0.2 * maxf(absf(_sun_slope.x), absf(_sun_slope.y))) + 16.0
	var bounds = Rect2(rect.position + _sun_slope * _altitude, rect.size).grow(margin)
	var first = Vector2i((bounds.position / period()).floor())
	var last = Vector2i((bounds.end / period()).floor())
	var required = Rect2i(first, last - first + Vector2i.ONE)
	if required == _last_fields:
		return
	_last_fields = required
	for key in fields.keys():
		if not required.has_point(key):
			fields[key].visible = false
			fields[key].queue_free()
			fields.erase(key)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var key = Vector2i(x, y)
			if fields.has(key):
				continue
			var field = Node3D.new()
			field.position = _field_position(key)
			field.visible = _enabled and _lighting
			for batch in instances:
				var view = MultiMeshInstance3D.new()
				view.multimesh = batch
				view.material_override = material
				view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				field.add_child(view)
			add_child(field)
			fields[key] = field

func clear() -> void:
	for field in fields.values():
		field.visible = false
		field.queue_free()
	fields.clear()
	_last_fields = Rect2i()
	instances.clear()
