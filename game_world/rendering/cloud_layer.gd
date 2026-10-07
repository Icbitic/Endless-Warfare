class_name CloudLayer
extends Node3D

# The visible map is covered by a few repeated sky fields. Each field is one
# shadow-only MultiMesh, sharing the same GPU buffer, mesh and material. Clouds
# are presentation geometry, never world entities or per-cloud scene nodes.
const PERIOD = 2048
const SPACING = 128
var fields: Dictionary[Vector2i, MultiMeshInstance3D] = {}
var material: ShaderMaterial
var instances: MultiMesh
var _last_fields = Rect2i()
var _enabled = true
var _lighting = true
var _altitude = 64.0 * FoliageChunkBuilder.HEIGHT_SCALE
var _scale = 72.0
var _sun_slope = Vector2(-0.7, -0.8)

func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/cloud_caster.gdshader")

func bind_seed(seed_value: int) -> void:
	clear()
	var buffer = PackedFloat32Array()
	for y in range(PERIOD / SPACING):
		for x in range(PERIOD / SPACING):
			var key = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x434c4f55)
			var variety = float(key & 65535) / 65535.0
			var chance = float(FoliageChunkBuilder._hash(x, y, seed_value ^ 0x534b59) & 65535) / 65535.0
			var px = (x + 0.5) * SPACING + (float((key >> 16) & 31) / 31.0 - 0.5) * 46.0
			var py = (y + 0.5) * SPACING + (float((key >> 21) & 31) / 31.0 - 0.5) * 46.0
			var scale_value = Vector3(62 + variety * 26, 40 * FoliageChunkBuilder.HEIGHT_SCALE, (56 + variety * 20) * FoliageChunkBuilder.GROUND_SCALE)
			FoliageChunkBuilder._append_instance(buffer, Vector3(px, 0, py * FoliageChunkBuilder.GROUND_SCALE), scale_value, Vector4(px, py, variety, chance))
	instances = MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.mesh = CloudMeshBuilder.make_mesh()
	instances.instance_count = buffer.size() / FoliageChunkBuilder.INSTANCE_FLOATS
	instances.buffer = buffer
	# Include the full shader motion and every bounded altitude/scale setting.
	instances.custom_aabb = AABB(Vector3(-250, -32, -250 * FoliageChunkBuilder.GROUND_SCALE), Vector3(2548, 544, 2548 * FoliageChunkBuilder.GROUND_SCALE))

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
	if instances == null:
		return
	# Include clouds whose bodies are outside the view but whose shadows enter
	# it. Sky geometry streams independently of terrain chunks or simulation.
	var margin = _altitude * maxf(absf(_sun_slope.x), absf(_sun_slope.y)) + _scale * 1.6 + 8.0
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
			var field = MultiMeshInstance3D.new()
			field.multimesh = instances
			field.material_override = material
			field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			field.position = Vector3(x * PERIOD, 0, y * PERIOD * FoliageChunkBuilder.GROUND_SCALE)
			field.visible = _enabled and _lighting
			add_child(field)
			fields[key] = field

func clear() -> void:
	for field in fields.values():
		field.visible = false
		field.queue_free()
	fields.clear()
	_last_fields = Rect2i()
	instances = null
