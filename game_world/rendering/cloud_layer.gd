class_name CloudLayer
extends Node3D

# A few sky fields repeat three shared cloud families. Each field has one batch
# per family, never a node per cloud. Motion is entirely GPU presentation.
const PERIOD = 2048
const SPACING = 256
var fields: Dictionary[Vector2i, Node3D] = {}
var material: ShaderMaterial
var instances: Array[MultiMesh] = []
var _last_fields = Rect2i()
var _enabled = true
var _lighting = true
var _altitude = 64.0 * FoliageChunkBuilder.HEIGHT_SCALE
var _scale = 96.0
var _sun_slope = Vector2(-0.7, -0.8)
var _render_origin = Vector2.ZERO

func _field_position(key: Vector2i) -> Vector3:
	var local = Vector2(key * PERIOD) - _render_origin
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
	clear()
	var buffers: Array[PackedFloat32Array] = []
	for family in range(CloudMeshBuilder.FAMILIES):
		buffers.append(PackedFloat32Array())
	var band_phase = float(FoliageChunkBuilder._hash(0, 0, seed_value ^ 0x42414e44) & 65535) / 65535.0 * TAU
	for y in range(PERIOD / SPACING):
		for x in range(PERIOD / SPACING):
			var key = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x434c4f55)
			var variety = float(key & 65535) / 65535.0
			var chance = float(FoliageChunkBuilder._hash(x, y, seed_value ^ 0x534b59) & 65535) / 65535.0
			var px = (x + 0.5) * SPACING + (float((key >> 16) & 31) / 31.0 - 0.5) * 112.0
			var py = (y + 0.5) * SPACING + (float((key >> 21) & 31) / 31.0 - 0.5) * 96.0 + sin(x * TAU / (PERIOD / SPACING) + band_phase) * 28.0
			var scale_value = Vector3(76 + variety * 48, (26 + variety * 12) * FoliageChunkBuilder.HEIGHT_SCALE, (74 + chance * 38) * FoliageChunkBuilder.GROUND_SCALE)
			var family = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x46414d49) % CloudMeshBuilder.FAMILIES
			FoliageChunkBuilder._append_instance(buffers[family], Vector3(px, 0, py * FoliageChunkBuilder.GROUND_SCALE), scale_value, Vector4(px, py, variety, chance))
	for family in range(CloudMeshBuilder.FAMILIES):
		var batch = MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_custom_data = true
		batch.mesh = CloudMeshBuilder.make_mesh(family)
		batch.instance_count = buffers[family].size() / FoliageChunkBuilder.INSTANCE_FLOATS
		batch.buffer = buffers[family]
		# Bounds include long tails, shader drift and every altitude/scale setting.
		batch.custom_aabb = AABB(Vector3(-384, -32, -384 * FoliageChunkBuilder.GROUND_SCALE), Vector3(2816, 544, 2816 * FoliageChunkBuilder.GROUND_SCALE))
		instances.append(batch)

func set_parameter(key: String, value: Variant) -> void:
	if key in ["animation_time", "environmental_animation", "cloud_coverage", "cloud_scale", "cloud_speed", "cloud_direction", "cloud_altitude"] and material:
		material.set_shader_parameter(key, value)
	if key == "cloud_shadows":
		_enabled = value
	elif key == "foliage_lighting":
		_lighting = value
	elif key == "cloud_altitude":
		_altitude = value
	elif key == "cloud_scale":
		_scale = value
	elif key == "cloud_sun_slope":
		_sun_slope = value
	for field in fields.values():
		field.visible = _enabled and _lighting

func sync_region(rect: Rect2) -> void:
	if instances.is_empty():
		return
	# Include clouds whose bodies are outside the view but whose shadows enter
	# it. Sky geometry streams independently of terrain chunks or simulation.
	var margin = _altitude * maxf(absf(_sun_slope.x), absf(_sun_slope.y)) + _scale * 2.0 + 16.0
	var bounds = rect.grow(margin)
	var first = Vector2i((bounds.position / PERIOD).floor())
	var last = Vector2i((bounds.end / PERIOD).floor())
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
