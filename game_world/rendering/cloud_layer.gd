class_name CloudLayer
extends SubViewport

# A few sky fields repeat four shared cloud families. Each field has one batch
# per family. This viewport rasterizes their ground footprints on its own.
const BASE_PERIOD = 2048
const BASE_SCALE = 96.0
const SPACING = 256
const MASK_STRIDE = 2
const MASK_MAX_SIDE = 768
const MASK_PADDING = 64
const INSTANCE_FLOATS = FoliageChunkBuilder.INSTANCE_FLOATS + 4
const PoseCache = preload("res://core/rendering/cloud_pose_cache.gd")
class CloudBatch extends MultiMeshInstance3D:
	var visible_roots = PackedInt32Array()

var fields: Dictionary[Vector2i, Node3D] = {}
var material: ShaderMaterial
var instances: Array[MultiMesh] = []
var mask_camera: Camera3D
var mask_scale = Vector2.ONE
var _last_fields = Rect2i()
var _view_bounds = Rect2()
var _culled_clock = INF
var _instance_buffers: Array[PackedFloat32Array] = []
var _enabled = true
var _lighting = true
var _sunlit = true
var _altitude = 2048.0 * FoliageChunkBuilder.HEIGHT_SCALE
var _scale = 1536.0
var _spacing = SPACING
var _seed = 0
var _bound = false
var _sun_slope = Vector2(-0.7, -0.8)
var _render_origin = Vector2.ZERO
var pose_cache: RefCounted
var _cached_pose_enabled = true
var _animation_time = -1.0
var _environmental_animation = true
var _speed = 16.0
var _direction = Vector2(0.943858,0.330350)
var _clock = 0.0
var presentation_active = true
var _coverage = 0.42
var _active_instance_filter = true
var _cover_softness = 0.0
var _coverage_reserve = 0.0
var _coverage_ceiling = 0.42
var pool_builds = 0

func period() -> float:
	# Scale spacing with body size to retain long sunny intervals. The small
	# settings are also useful for close-up receiver regression fixtures.
	return BASE_PERIOD * _scale / BASE_SCALE

func _projection_reach() -> float:
	return _scale * (2.5 + _sun_slope.length() * 0.5 * FoliageChunkBuilder.HEIGHT_SCALE)

func _update_bounds() -> void:
	# Cull the projected footprint on the ground, including the full throw
	# of elevated lobes at low sun. The source cloud bodies stay offscreen.
	var throw = -_sun_slope * _altitude
	var radius = _projection_reach()
	var bounds = AABB(Vector3(throw.x - radius, -1.0, (throw.y - radius) * FoliageChunkBuilder.GROUND_SCALE),
		Vector3(period() + radius * 2.0, 2.0, (period() + radius * 2.0) * FoliageChunkBuilder.GROUND_SCALE))
	for batch in instances:
		batch.custom_aabb = bounds
	for field in fields.values():
		for view: CloudBatch in field.get_children():
			view.multimesh.custom_aabb = bounds
	_culled_clock = INF

static func _cloud_multimesh(mesh: Mesh, capacity: int) -> MultiMesh:
	var batch = MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.use_custom_data = true
	batch.mesh = mesh
	batch.instance_count = capacity
	return batch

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
	process_mode = Node.PROCESS_MODE_ALWAYS
	own_world_3d = true
	transparent_bg = true
	use_hdr_2d = true # Preserve linear, additive cloud-surface heights in the mask.
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	mask_camera = Camera3D.new()
	mask_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	mask_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	add_child(mask_camera)
	mask_camera.current = true
	_clock = fposmod(Time.get_ticks_usec()/1000000.0,3600.0)
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/cloud_caster.gdshader")

func shade_visible() -> bool:
	return presentation_active and _enabled and _lighting and _sunlit and _coverage > 0.0

func shade_edge_axes() -> Vector4:
	# The solar disc projects to an ellipse on the ground. Low sun stretches
	# the penumbra most along the direction of the cast shadow.
	var ground_scale = FoliageChunkBuilder.GROUND_SCALE
	var slope = Vector2(_sun_slope.x, _sun_slope.y * ground_scale)
	var along = slope.normalized() if slope.length_squared() > 0.000001 else Vector2.RIGHT
	var across = along.orthogonal()
	var obliquity = 1.0 + slope.length_squared()
	var radius = _altitude * tan(deg_to_rad(0.27)) * WorldTypes.PIXELS_PER_UNIT
	along *= clampf(radius * obliquity, 2.0, 48.0)
	across *= clampf(radius * sqrt(obliquity), 2.0, 32.0)
	return Vector4(along.x, along.y / ground_scale, across.x, across.y / ground_scale)

func sync_camera(source: Camera3D, raster_size: Vector2i) -> void:
	if not shade_visible():
		render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	var stride = MASK_STRIDE
	while maxi(raster_size.x, raster_size.y) > MASK_MAX_SIDE * stride:
		stride *= 2
	# Keep the solar-disc taps inside the mask at the edges of the camera.
	var padded_size = Vector2(raster_size) + Vector2.ONE * float(MASK_PADDING * 2)
	var target_size = Vector2i((padded_size / float(stride)).ceil()).max(Vector2i(2, 2))
	if size != target_size: size = target_size
	mask_scale = Vector2(raster_size) / Vector2(size * stride)
	mask_camera.transform = source.transform
	mask_camera.near = source.near
	mask_camera.far = source.far
	mask_camera.size = source.size / mask_scale.y
	render_target_update_mode = SubViewport.UPDATE_WHEN_PARENT_VISIBLE

func bind_seed(seed_value: int) -> void:
	_seed = seed_value
	_bound = true
	clear()
	pool_builds += 1
	_coverage_ceiling = minf(1.0,maxf(_coverage + _cover_softness * 0.5,_coverage_reserve))
	var field_scale = _scale / BASE_SCALE
	material.set_shader_parameter("cloud_period", period())
	var buffers: Array[PackedFloat32Array] = []
	for family in range(CloudMeshBuilder.FAMILIES):
		buffers.append(PackedFloat32Array())
	var band_phase = float(FoliageChunkBuilder._hash(0, 0, seed_value ^ 0x42414e44) & 65535) / 65535.0 * TAU
	var coverage_gpu = PackedFloat32Array([_coverage_ceiling])[0]
	for y in range(BASE_PERIOD / _spacing):
		for x in range(BASE_PERIOD / _spacing):
			var key = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x434c4f55)
			var variety = float(key & 65535) / 65535.0
			var scatter = float(FoliageChunkBuilder._hash(x, y, seed_value ^ 0x534b59) & 65535) / 65535.0
			# Correlated sky cover creates loose groups and sunny openings. A
			# periodic planning field meets exactly across every repeated sky tile.
			var weather = _weather(Vector2(x, y) / 2.0, seed_value)
			var chance = lerpf(scatter, weather, 0.60)
			# These roots previously submitted every puff vertex only to collapse
			# it to zero in the shader. Match the GPU's float threshold exactly.
			if _active_instance_filter and (coverage_gpu <= 0.0 or PackedFloat32Array([chance])[0] > coverage_gpu): continue
			var spacing_gain = float(_spacing) / SPACING
			var px = (x + 0.5) * _spacing + (float((key >> 16) & 31) / 31.0 - 0.5) * 112.0 * spacing_gain
			var py = (y + 0.5) * _spacing + (float((key >> 21) & 31) / 31.0 - 0.5) * 96.0 * spacing_gain + sin(x * TAU / (BASE_PERIOD / _spacing) + band_phase) * 28.0
			var body_size = lerpf(0.55, 1.35, variety * variety)
			var scale_value = Vector3(104 * body_size, (26 + variety * 12) * FoliageChunkBuilder.HEIGHT_SCALE, (82 + scatter * 30) * body_size * FoliageChunkBuilder.GROUND_SCALE)
			var family = FoliageChunkBuilder._hash(x, y, seed_value ^ 0x46414d49) % CloudMeshBuilder.FAMILIES
			FoliageChunkBuilder._append_instance(buffers[family], Vector3(px * field_scale, 0, py * field_scale * FoliageChunkBuilder.GROUND_SCALE), scale_value, Vector4(px * field_scale, py * field_scale, variety, chance))
	var roots = PackedFloat32Array()
	var anchors = PackedFloat32Array()
	for family in range(CloudMeshBuilder.FAMILIES):
		var data = buffers[family]
		var packed = PackedFloat32Array()
		for offset in range(0, data.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
			packed.append_array(data.slice(offset, offset + 12))
			packed.append_array(PackedFloat32Array([roots.size() / 8, 0.0, 0.0, 1.0]))
			packed.append_array(data.slice(offset + 12, offset + 16))
			roots.append_array(data.slice(offset+12,offset+16))
			roots.append_array(PackedFloat32Array([data[offset],data[offset+5],data[offset+10],family]))
		var batch = _cloud_multimesh(CloudMeshBuilder.make_mesh(family), packed.size() / INSTANCE_FLOATS)
		batch.buffer = packed
		instances.append(batch)
		_instance_buffers.append(packed)
		var center: Vector3 = CloudMeshBuilder._lobes(family)[0][0]
		anchors.append_array(PackedFloat32Array([center.x,center.y,center.z,fposmod(family*0.23,1.0)]))
	_update_bounds()
	pose_cache = PoseCache.new()
	pose_cache.enabled = _cached_pose_enabled
	pose_cache.configure(material,roots,anchors)
	_update_cloud_poses()

func _process(delta: float) -> void:
	_clock = fposmod(_clock+delta,3600.0)
	if shade_visible(): _update_cloud_poses()

func _update_cloud_poses() -> void:
	if not pose_cache: return
	# The ordinary and cached vertex paths share this frame clock, including
	# engine time scaling. Like shader TIME, it can advance while gameplay is
	# paused; hidden overview frames keep time without dispatching GPU work.
	if _animation_time < 0.0: material.set_shader_parameter("cloud_frame_time",_clock)
	var clock = _pose_clock()
	pose_cache.update(clock,_scale,_speed,period(),_direction,_altitude)
	if shade_visible(): _select_visible_roots(clock)

func _pose_clock() -> float:
	if not _environmental_animation or _speed <= 0.0: return 0.0
	return _animation_time if _animation_time >= 0.0 else _clock

func _select_visible_roots(clock: float) -> void:
	if _culled_clock == clock or fields.is_empty(): return
	_culled_clock = clock
	# Keep the mask's padding and the complete distorted body, not just its
	# centre, inside the culling calculation. All coordinates are field local.
	var reach = _projection_reach() + 16.0 + float(MASK_PADDING) / WorldTypes.PIXELS_PER_UNIT
	var sky_bounds = Rect2(_view_bounds.position + _sun_slope * _altitude, _view_bounds.size).grow(reach)
	var field_period = period()
	var flow = _speed * clock
	var drift = _direction * flow
	var crosswind = Vector2(-_direction.y, _direction.x) * (_scale * 0.0520833)
	var sway = flow * TAU / (_scale * 4.375)
	var footprint_bounds: Dictionary[Vector2i, Rect2] = {}
	for key in fields:
		footprint_bounds[key] = Rect2(sky_bounds.position - Vector2(key) * field_period, sky_bounds.size)
	for family in range(_instance_buffers.size()):
		var data = _instance_buffers[family]
		var centres = PackedVector2Array()
		centres.resize(data.size() / INSTANCE_FLOATS)
		for index in range(centres.size()):
			var offset = index * INSTANCE_FLOATS + 16
			var start = Vector2(data[offset], data[offset + 1])
			var variety = data[offset + 2]
			var phase = variety * TAU
			var pace = 0.96 + fposmod(variety * 7.31, 1.0) * 0.08
			centres[index] = (start + drift * pace + crosswind * (sin(sway + phase) - sin(phase))).posmod(field_period)
		for key in fields:
			var view: CloudBatch = fields[key].get_child(family)
			var bounds = footprint_bounds[key]
			var visible_roots = PackedInt32Array()
			for index in range(centres.size()):
				if bounds.has_point(centres[index]): visible_roots.append(index)
			if visible_roots == view.visible_roots: continue
			view.visible_roots = visible_roots
			if not visible_roots.is_empty():
				var active_buffer = PackedFloat32Array()
				for index in visible_roots:
					var offset = index * INSTANCE_FLOATS
					active_buffer.append_array(data.slice(offset, offset + INSTANCE_FLOATS))
				active_buffer.resize(data.size())
				view.multimesh.buffer = active_buffer
			view.multimesh.visible_instance_count = visible_roots.size()

func _exit_tree() -> void:
	if pose_cache: pose_cache.close()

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
	if key == "animation_time": _animation_time = value
	elif key == "environmental_animation":
		_environmental_animation = value
		_culled_clock = INF
	elif key == "cloud_speed":
		_speed = value
		_culled_clock = INF
	elif key == "cloud_direction":
		_direction = value
		_culled_clock = INF
	elif key == "cloud_cached_deformation":
		_cached_pose_enabled = bool(value)
		if pose_cache: pose_cache.set_enabled(_cached_pose_enabled)
	elif key == "cloud_active_instance_filter" and _active_instance_filter != bool(value):
		_active_instance_filter = bool(value)
		if _bound: bind_seed(_seed)
	elif key == "cloud_coverage" and _coverage != float(value):
		_coverage = float(value)
		if _bound and _active_instance_filter and _coverage + _cover_softness * 0.5 > _coverage_ceiling + 0.000001: bind_seed(_seed)
	elif key == "cloud_cover_softness":
		_cover_softness = maxf(0.0,float(value))
		if _bound and _active_instance_filter and _coverage + _cover_softness * 0.5 > _coverage_ceiling + 0.000001: bind_seed(_seed)
	elif key == "cloud_cover_reserve":
		_coverage_reserve = clampf(float(value),0.0,1.0)
		if _bound and _active_instance_filter and _coverage_reserve > _coverage_ceiling + 0.000001: bind_seed(_seed)
	elif key == "cloud_trim_pool" and bool(value):
		_coverage_reserve = minf(1.0,_coverage + _cover_softness * 0.5)
		if _bound and _active_instance_filter and _coverage_ceiling > _coverage_reserve + 0.000001: bind_seed(_seed)
	if key in ["animation_time", "environmental_animation", "cloud_coverage", "cloud_cover_softness", "cloud_scale", "cloud_speed", "cloud_direction", "cloud_altitude"] and material:
		material.set_shader_parameter(key, value)
	if key == "cloud_shadows":
		_enabled = value
	elif key == "foliage_lighting":
		_lighting = value
	elif key == "object_sun":
		_sunlit = value.y > 0.02
	elif key == "cloud_altitude":
		_altitude = value
		_update_bounds()
	elif key == "cloud_scale" and _scale != value:
		_scale = value
		if _bound:
			bind_seed(_seed)
	elif key == "cloud_spacing" and _spacing != int(value):
		_spacing = clampi(int(value), 64, 512)
		if _bound:
			bind_seed(_seed)
	elif key == "cloud_sun_slope":
		_sun_slope = value
		material.set_shader_parameter("cloud_sun_slope", value)
		_update_bounds()
	for field in fields.values():
		field.visible = _enabled and _lighting and _sunlit
	if key in ["animation_time","environmental_animation","cloud_scale","cloud_speed","cloud_direction","cloud_altitude","cloud_cached_deformation"]:
		_update_cloud_poses()

func sync_region(rect: Rect2) -> void:
	if instances.is_empty():
		return
	if rect != _view_bounds:
		_view_bounds = rect
		_culled_clock = INF
	# Include clouds whose bodies are outside the view but whose shadows enter
	# it. Sky geometry streams independently of terrain chunks or simulation.
	var margin = _projection_reach()
	margin += 16.0 + float(MASK_PADDING) / WorldTypes.PIXELS_PER_UNIT
	var bounds = Rect2(rect.position + _sun_slope * _altitude, rect.size).grow(margin)
	var first = Vector2i((bounds.position / period()).floor())
	var last = Vector2i((bounds.end / period()).floor())
	var required = Rect2i(first, last - first + Vector2i.ONE)
	if required == _last_fields:
		if shade_visible(): _select_visible_roots(_pose_clock())
		return
	_last_fields = required
	_culled_clock = INF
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
			field.visible = _enabled and _lighting and _sunlit
			for batch in instances:
				var view = CloudBatch.new()
				view.multimesh = _cloud_multimesh(batch.mesh, batch.instance_count)
				view.multimesh.custom_aabb = batch.custom_aabb
				view.multimesh.visible_instance_count = 0
				view.material_override = material
				view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				field.add_child(view)
			add_child(field)
			fields[key] = field
	if shade_visible(): _select_visible_roots(_pose_clock())

func clear() -> void:
	if pose_cache:
		pose_cache.close()
		pose_cache = null
	for field in fields.values():
		field.visible = false
		field.queue_free()
	fields.clear()
	_last_fields = Rect2i()
	_view_bounds = Rect2()
	_culled_clock = INF
	instances.clear()
	_instance_buffers.clear()
