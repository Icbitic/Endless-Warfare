extends RefCounted

# Each joined cloud has one affine pose shared by its contour vertices and
# repeated sky fields. The small continuous contour warp stays in both shaders.
const Program = preload("res://core/rendering/cloud_pose_compute.gd")
const Original = preload("res://core/rendering/cloud_caster.gdshader")
const Cached = preload("res://core/rendering/cloud_caster_cached.gdshader")
var pending = false
var ready = false
var enabled = true
var active = true
var material: ShaderMaterial
var texture = Texture2DRD.new()
var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _roots: RID
var _anchors: RID
var _output: RID
var _set: RID
var _rows = 0
var _last = PackedFloat32Array()

func configure(target: ShaderMaterial, roots: PackedFloat32Array, anchors: PackedFloat32Array) -> void:
	material = target
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() != "forward_plus": return
	_rows = roots.size()/8
	if _rows == 0: return
	pending = true
	RenderingServer.call_on_render_thread(_initialize_gpu.bind(roots.to_byte_array(),anchors.to_byte_array()))

func update(clock: float, scale: float, speed: float, period: float, direction: Vector2, altitude: float) -> void:
	if not active or not pending and not ready or not enabled and not pending: return
	var values = PackedFloat32Array([clock,scale,speed,period,direction.x,direction.y,altitude,_rows])
	if values == _last: return
	_last = values
	RenderingServer.call_on_render_thread(_update_gpu.bind(values.to_byte_array()))

func set_enabled(value: bool) -> void:
	enabled = value
	_apply()

func _apply() -> void:
	var desired = Cached if enabled and ready else Original
	if material.shader == desired: return
	var values = {}
	for uniform in material.shader.get_shader_uniform_list():
		var value = material.get_shader_parameter(uniform.name)
		if value != null: values[uniform.name] = value
	material.shader = desired
	for key in values: material.set_shader_parameter(key,values[key])
	if ready: material.set_shader_parameter("cloud_poses",texture)

func close() -> void:
	if not active: return
	active = false
	pending = false
	enabled = false
	_apply()
	RenderingServer.call_on_render_thread(_free_gpu)

func _activate() -> void:
	if not active or ready: return
	ready = true
	pending = false
	_apply()

func _unavailable() -> void:
	if not active: return
	pending = false
	ready = false
	_apply()

func _uniform(binding: int, type: int, rid: RID) -> RDUniform:
	var value = RDUniform.new()
	value.binding = binding
	value.uniform_type = type
	value.add_id(rid)
	return value

func _initialize_gpu(roots: PackedByteArray, anchors: PackedByteArray) -> void:
	if not active: return
	_rd = RenderingServer.get_rendering_device()
	if not _rd:
		_unavailable.call_deferred()
		return
	var usage = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	if not _rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT,usage):
		_unavailable.call_deferred()
		return
	var source = RDShaderSource.new()
	source.source_compute = Program.SOURCE
	var spirv = _rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		push_error("Cloud pose compute: " + spirv.compile_error_compute)
		_unavailable.call_deferred()
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	if not _shader.is_valid() or not _pipeline.is_valid():
		_unavailable.call_deferred()
		return
	_roots = _rd.storage_buffer_create(roots.size(),roots)
	_anchors = _rd.storage_buffer_create(anchors.size(),anchors)
	var format = RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	format.width = 4
	format.height = _rows
	format.usage_bits = usage
	_output = _rd.texture_create(format,RDTextureView.new(),[])
	_set = _rd.uniform_set_create([
		_uniform(0,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,_roots),
		_uniform(1,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,_anchors),
		_uniform(2,RenderingDevice.UNIFORM_TYPE_IMAGE,_output)],_shader,0)
	if not _output.is_valid() or not _set.is_valid():
		_unavailable.call_deferred()
		return
	texture.texture_rd_rid = _output

func _update_gpu(values: PackedByteArray) -> void:
	if not active or not _set.is_valid(): return
	var list = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list,_pipeline)
	_rd.compute_list_bind_uniform_set(list,_set,0)
	_rd.compute_list_set_push_constant(list,values,values.size())
	_rd.compute_list_dispatch(list,ceili(_rows/64.0),1,1)
	_rd.compute_list_end()
	if pending: _activate.call_deferred()

func _free_gpu() -> void:
	texture.texture_rd_rid = RID()
	if not _rd: return
	for rid in [_set,_shader,_roots,_anchors,_output]:
		if rid.is_valid(): _rd.free_rid(rid)
