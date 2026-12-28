class_name LightloomReceiverCache
extends RefCounted

# The shared artist and variant textures use rectangular shelves. Per-root
# lighting is a linear stream of opaque pixels, addressed by each painting's
# centroid alpha. Only the last row of a chunk can have padding.
const PaintAtlas = preload("res://core/rendering/lightloom_paint_atlas.gd")
const CACHE_WIDTH = 512
const MIN_WIDTH = 320 # Preserve eight original Grove columns when every root is 40px.
# Full-precision probe distances, two bounded light weights and a tracing field.
const BYTES_PER_TEXEL = 3 * 4 + 2 * 2
# At the normal 20-minute day the sun travels 0.3 degrees/second.
# Begin a little before half a degree so most of the sweep stays within it.
const LIGHT_STEP_DEGREES = 0.4
const REFRESH_FRAMES = 24
const IMMEDIATE_STEP_DEGREES = 1.0
const Program = preload("res://core/rendering/lightloom_receiver_compute.gd")
const Trace = preload("res://core/rendering/canopy_trace.gdshaderinc")
const CachedShader = preload("res://core/rendering/lightloom_tree_cached.gdshader")
const Receiving = preload("res://core/rendering/lightloom_receiving.gdshaderinc")
var paint_atlas = PaintAtlas.new()
var supported = false
var enabled = true
var temporal_budget = true
var _submitted_direction = Vector3.ZERO
var _refresh: Array[Entry] = []
var _per_frame = 1
var pending = 0
var dispatches = 0
var direction = Vector3(-0.447, 0.639, -0.624).normalized()
var entries: Array[Entry] = []
var parameters = {}
var _receiver_texture: ImageTexture
var _centroid_texture: ImageTexture
var _empty_neighbours: ImageTexture
var _shape_data: PackedByteArray
var _source: String
var _owns_gpu = false
var _variant_count = 0
var _variant_sizes: Array[Vector2i] = []
var _variant_atlas_size: Vector2i
var _variant_max_size = Vector2i.ZERO
# Rendering-thread resources only.
var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _sampler: RID
var _shapes: RID
var _receivers: RID
var _centroids: RID
var _sun_fields: RID
var _footprint: RID
var _footprint_set: RID
var _capacity = 0
var _sun_field_direction = Vector3.ZERO

class Entry:
	extends RefCounted
	var active = true
	var contributing = true
	var submitted_direction = Vector3.ZERO
	var ready = false
	var pending = true
	var size: Vector2i
	var count = 0
	var max_size = Vector2i.ZERO
	var probes = Texture2DRD.new()
	var visibility = Texture2DRD.new()
	var neighbour_texture: Texture2D
	# These RIDs are only created/used/freed on the rendering thread.
	var probe_rid: RID
	var visibility_rid: RID
	var ray_field: RID
	var buffer_rid: RID
	var uniform_set: RID

func configure(library: MeshObjectLibrary, sun_direction: Vector3) -> void:
	if _owns_gpu: close()
	supported = RenderingServer.get_current_rendering_method() == "forward_plus" and DisplayServer.get_name() != "headless"
	if not supported: return
	direction = sun_direction.normalized()
	_submitted_direction = direction
	var variants = library.lightloom_entries + library.detail_lightloom_entries
	_variant_count = variants.size()
	if variants.is_empty():
		supported = false
		return
	_variant_sizes.clear()
	var by_material = {}
	_variant_max_size = Vector2i.ZERO
	for variant in variants:
		by_material[variant.bundle.material] = _variant_sizes.size()
		_variant_sizes.append(variant.bundle.native_size)
		_variant_max_size = _variant_max_size.max(variant.bundle.native_size)
	for part in library.batches:
		if by_material.has(part.material) and part.role == "leaves" and part.get("water_reflection", true):
			part.receiver_variant = by_material[part.material]
			part.receiver_size = _variant_sizes[part.receiver_variant]
			part.receiver_pixels = variants[part.receiver_variant].bundle.opaque_pixels
	var layout = pack_native_rects(_variant_sizes)
	_variant_atlas_size = layout.size
	var receivers = Image.create(layout.size.x, layout.size.y, false, Image.FORMAT_RGBAF)
	var centroids = Image.create(receivers.get_width(), receivers.get_height(), false, Image.FORMAT_RGBAF)
	var shapes = PackedFloat32Array()
	for index in range(variants.size()):
		var bundle: Dictionary = variants[index].bundle
		var material: ShaderMaterial = bundle.material
		var native: Vector2i = bundle.native_size
		var origin: Vector2i = layout.origins[index]
		var source: Image = material.get_shader_parameter("lightloom_receiver_field").get_image()
		var centers: Image = material.get_shader_parameter("lightloom_shadow_centroids").get_image()
		receivers.blit_rect(source, Rect2i(Vector2i.ZERO, source.get_size()), origin)
		centroids.blit_rect(centers, Rect2i(Vector2i.ZERO, centers.get_size()), origin)
		shapes.append_array(PackedFloat32Array([native.x,native.y,bundle.probe.count,material.get_shader_parameter("object_shadow_probe_padding"),origin.x,origin.y,0.0,0.0]))
		for shape in range(8):
			var center: Vector4 = bundle.probe.centers[shape]
			var radius: Vector4 = bundle.probe.radii[shape]
			shapes.append_array(PackedFloat32Array([center.x,center.y,center.z,center.w,radius.x,radius.y,radius.z,radius.w]))
	_receiver_texture = ImageTexture.create_from_image(receivers)
	_centroid_texture = ImageTexture.create_from_image(centroids)
	paint_atlas.configure(variants, layout, _receiver_texture, _centroid_texture)
	_empty_neighbours = ImageTexture.create_from_image(Image.create(1,1,false,Image.FORMAT_RGBAF))
	_shape_data = shapes.to_byte_array()
	_source = Program.SOURCE.replace("// TRACE_FUNCTIONS", Trace.get_code()).replace("// RECEIVING_FUNCTIONS", Receiving.get_code())
	_owns_gpu = true
	RenderingServer.call_on_render_thread(_initialize_gpu)

static func pack_native_rects(sizes: Array[Vector2i]) -> Dictionary:
	var width = MIN_WIDTH
	for size in sizes: width = maxi(width,size.x)
	var origins: Array[Vector2i] = []
	var cursor = Vector2i.ZERO
	var row_height = 0
	for size in sizes:
		assert(size.x > 0 and size.y > 0)
		if cursor.x+size.x > width:
			cursor = Vector2i(0,cursor.y+row_height)
			row_height = 0
		origins.append(cursor)
		cursor.x += size.x
		row_height = maxi(row_height,size.y)
	return {"size":Vector2i(width,maxi(1,cursor.y+row_height)),"origins":origins}

# Worker-owned instance arrays are still private here. Encode the atlas
# address in the final buffer once, before it reaches the render thread.
static func prepare_chunk(buffers: Array[PackedFloat32Array], reflected: Array[PackedFloat32Array], batches: Array[Dictionary]) -> Dictionary:
	const STRIDE = FoliageChunkBuilder.INSTANCE_FLOATS
	var count = 0
	var pixels = 0
	var parts = {}
	var largest = Vector2i.ZERO
	for index in range(buffers.size()):
		var source = buffers[index]
		if source.is_empty() or not batches[index].has("receiver_variant"): continue
		if not WoodlandPropBatch._supported(source, LightloomTreeGeometry.DISPLAY_SCALE): continue
		parts[index] = true
		largest = largest.max(batches[index].receiver_size)
		@warning_ignore("integer_division")
		var roots = source.size() / STRIDE
		count += roots
		pixels += roots * batches[index].receiver_pixels
	if count == 0: return {}
	assert(pixels > 0 and pixels < 16777216, "native cache addresses remain exact in float instance data")
	var size = Vector2i(mini(CACHE_WIDTH, pixels), ceili(float(pixels) / CACHE_WIDTH))
	var data = PackedFloat32Array()
	data.resize(count * 8)
	var paint = {"main": PackedFloat32Array(), "shore": PackedFloat32Array()}
	var first = 0
	var slot = 0
	for index in parts:
		var source = buffers[index]
		var mirrors = reflected[index]
		var addresses = {}
		for offset in range(0, source.size(), STRIDE):
			data[slot * 8] = batches[index].receiver_variant
			data[slot * 8 + 1] = source[offset + 14]
			data[slot * 8 + 2] = source[offset + 15]
			data[slot * 8 + 3] = 1.0
			data[slot * 8 + 4] = first
			# The negative range is reserved for packed receiver addresses.
			var address = -float(first + 1)
			first += batches[index].receiver_pixels
			source[offset + 13] = address
			if not mirrors.is_empty():
				addresses[Vector2(source[offset + 3],source[offset + 11])] = address
			slot += 1
		# Shore culling may leave only a subset of the original roots.
		for offset in range(0, mirrors.size(), STRIDE):
			mirrors[offset + 13] = addresses[Vector2(mirrors[offset + 3],mirrors[offset + 11])]
		PaintAtlas.append(paint.main, source, batches[index].receiver_variant)
		PaintAtlas.append(paint.shore, mirrors, batches[index].receiver_variant)
	return {"paint":paint, "parts":parts, "count":slot, "size":size, "max_size":largest, "data":data.to_byte_array()}

func create_chunk(prepared: Dictionary, neighbours: Texture2D) -> Dictionary:
	if not supported or prepared.is_empty(): return {}
	var entry = Entry.new()
	entry.count = prepared.count
	entry.size = prepared.size
	entry.max_size = prepared.max_size
	entry.neighbour_texture = neighbours if neighbours else _empty_neighbours
	entries.append(entry)
	entry.submitted_direction = direction
	pending += 1
	RenderingServer.call_on_render_thread(_create_gpu.bind(entry,prepared.data,direction))
	return {"entry":entry,"parts":prepared.parts,"paint":prepared.paint}

func bind_material(entry: Entry, material: ShaderMaterial) -> void:
	material.set_shader_parameter("lightloom_cache_probes",entry.probes)
	material.set_shader_parameter("lightloom_cache_visibility",entry.visibility)

func set_direction(value: Vector3, force: bool = false) -> void:
	var toward = value.normalized()
	if toward.is_equal_approx(direction) and not force: return
	direction = toward
	if supported and enabled:
		var travel = rad_to_deg(toward.angle_to(_submitted_direction)) if not _submitted_direction.is_zero_approx() else INF
		if temporal_budget and not force and travel < LIGHT_STEP_DEGREES: return
		_submitted_direction = toward
		# Cast shadows and radiance stay continuous. Only the much costlier
		# receiving rays inside the foliage can reuse their previous field.
		_update_contributors(force)

func set_contributing(entry: Entry, value: bool) -> void:
	if not entry.active or entry.contributing == value: return
	entry.contributing = value
	if not value or not supported or not enabled: return
	var target = direction if _submitted_direction.is_zero_approx() else _submitted_direction
	if entry.submitted_direction.is_equal_approx(target): return
	_queue_daylight(entry)
	if not temporal_budget: advance_daylight(true)

func _queue_daylight(entry: Entry) -> void:
	if _refresh.is_empty(): _per_frame = 1
	elif _refresh.has(entry): return
	_refresh.append(entry)
	_per_frame = maxi(_per_frame, ceili(float(_refresh.size()) / REFRESH_FRAMES))

func _update_contributors(force: bool = false) -> void:
	for entry in entries:
		if entry.contributing: _queue_daylight(entry)
	if force or not temporal_budget: advance_daylight(true)

# Climate is sampled before camera visibility. Decide the budget here,
# after the old island has been hidden and before drawing the new one.
# Only small changes to a ready receiver can wait for another frame.
func advance_daylight(force: bool = false) -> void:
	if _refresh.is_empty(): return
	var target = direction if _submitted_direction.is_zero_approx() else _submitted_direction
	var current: Array[Entry] = []
	var waiting: Array[Entry] = []
	for entry in _refresh:
		if not entry.active or not entry.contributing: continue
		if not force and current.size() >= _per_frame and entry.ready \
				and rad_to_deg(target.angle_to(entry.submitted_direction)) < IMMEDIATE_STEP_DEGREES:
			waiting.append(entry)
			continue
		entry.submitted_direction = target
		current.append(entry)
	_refresh = waiting
	if not current.is_empty():
		RenderingServer.call_on_render_thread(_update_gpu.bind(current, target))

func set_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	_refresh.clear()
	if supported and enabled:
		_submitted_direction = direction
		_update_contributors()

func set_parameter(key: String, value: Variant) -> void:
	if key == "lightloom_temporal_budget":
		temporal_budget = bool(value)
		_refresh.clear()
		_submitted_direction = Vector3.ZERO
		if supported and enabled and not temporal_budget:
			_submitted_direction = direction
			_update_contributors()
		return
	if key == "lightloom_cached_receiving":
		set_enabled(bool(value))
		return
	if key not in ["lightloom_coherent_shadows","lightloom_resolve_neighbour_overlap",
		"lightloom_exposed_receivers","canopy_local_shadows","directional_shadows_enabled"]: return
	parameters[key] = value

func settings_allow_receiving() -> bool:
	for key in ["lightloom_coherent_shadows","lightloom_resolve_neighbour_overlap",
		"lightloom_exposed_receivers","canopy_local_shadows","directional_shadows_enabled"]:
		if not parameters.get(key,true): return false
	return true

func release(entry: Entry) -> void:
	if not entry.active: return
	entry.active = false
	_refresh.erase(entry)
	entries.erase(entry)
	if entry.pending:
		entry.pending = false
		pending -= 1
	RenderingServer.call_on_render_thread(_free_entry_gpu.bind(entry))

func close() -> void:
	_refresh.clear()
	for entry in entries.duplicate(): release(entry)
	if _owns_gpu:
		RenderingServer.call_on_render_thread(_free_gpu)
		_owns_gpu = false
	supported = false

func _activate(entry: Entry) -> void:
	if not entry.active: return
	entry.ready = true
	if entry.pending:
		entry.pending = false
		pending -= 1

func _disable_gpu() -> void:
	_refresh.clear()
	# A failed/unsupported device uses the original shader and cannot keep
	# world readiness waiting forever for a cache that will never arrive.
	supported = false
	for entry in entries:
		if entry.pending:
			entry.pending = false
			pending -= 1
		entry.ready = false

func _initialize_gpu() -> void:
	_rd = RenderingServer.get_rendering_device()
	if not _rd:
		_disable_gpu.call_deferred()
		return
	var usage = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	for field in [RenderingDevice.DATA_FORMAT_R32G32_SFLOAT, RenderingDevice.DATA_FORMAT_R16G16_UNORM, RenderingDevice.DATA_FORMAT_R32_SFLOAT]:
		if not _rd.texture_is_format_supported_for_usage(field, usage):
			_disable_gpu.call_deferred()
			return
	var source = RDShaderSource.new()
	source.source_compute = _source
	var spirv = _rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		push_error("Lightloom receiving compute: " + spirv.compile_error_compute)
		_disable_gpu.call_deferred()
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	if not _pipeline.is_valid():
		_disable_gpu.call_deferred()
		return
	var sampler_state = RDSamplerState.new()
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_sampler = _rd.sampler_create(sampler_state)
	_shapes = _rd.storage_buffer_create(_shape_data.size(),_shape_data)
	_receivers = RenderingServer.texture_get_rd_texture(_receiver_texture.get_rid())
	_centroids = RenderingServer.texture_get_rd_texture(_centroid_texture.get_rid())
	var format = RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT
	format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	format.width = _variant_atlas_size.x
	format.height = _variant_atlas_size.y
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	_sun_fields = _rd.texture_create(format,RDTextureView.new(),[])

func _uniform(binding: int, type: int, ids: Array[RID]) -> RDUniform:
	var uniform = RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	for rid in ids: uniform.add_id(rid)
	return uniform

# The nine-tap filter consumes its source in the same compute list.
# One temporary buffer can serve every chunk, even during a daylight sweep.
func _reserve_footprint(pixels: int) -> void:
	if pixels <= _capacity: return
	if _footprint_set.is_valid(): _rd.free_rid(_footprint_set)
	if _footprint.is_valid(): _rd.free_rid(_footprint)
	_capacity = nearest_po2(pixels)
	_footprint = _rd.storage_buffer_create(_capacity * 4)
	_footprint_set = _rd.uniform_set_create([
		_uniform(0, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [_footprint])], _shader, 1)

func _create_gpu(entry: Entry, data: PackedByteArray, sun_direction: Vector3) -> void:
	if not entry.active or not _pipeline.is_valid(): return
	_reserve_footprint(entry.size.x * entry.size.y)
	entry.buffer_rid = _rd.storage_buffer_create(data.size(),data)
	var format = RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R32G32_SFLOAT
	format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	format.width = entry.size.x
	format.height = entry.size.y
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	entry.probe_rid = _rd.texture_create(format,RDTextureView.new(),[])
	format.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	entry.ray_field = _rd.texture_create(format,RDTextureView.new(),[])
	format.format = RenderingDevice.DATA_FORMAT_R16G16_UNORM
	entry.visibility_rid = _rd.texture_create(format,RDTextureView.new(),[])
	var neighbour_rid = RenderingServer.texture_get_rd_texture(entry.neighbour_texture.get_rid())
	entry.uniform_set = _rd.uniform_set_create([
		_uniform(0,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,[entry.buffer_rid]),
		_uniform(1,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,[_shapes]),
		_uniform(2,RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,[_sampler,_receivers]),
		_uniform(3,RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,[_sampler,_centroids]),
		_uniform(4,RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,[_sampler,neighbour_rid]),
		_uniform(5,RenderingDevice.UNIFORM_TYPE_IMAGE,[entry.probe_rid]),
		_uniform(6,RenderingDevice.UNIFORM_TYPE_IMAGE,[entry.visibility_rid]),
		_uniform(7,RenderingDevice.UNIFORM_TYPE_IMAGE,[entry.ray_field]),
		_uniform(8,RenderingDevice.UNIFORM_TYPE_IMAGE,[_sun_fields])],_shader,0)
	_dispatch_gpu(entry,sun_direction,true)
	entry.probes.texture_rd_rid = entry.probe_rid
	entry.visibility.texture_rd_rid = entry.visibility_rid
	_activate.call_deferred(entry)

func _dispatch_gpu(entry: Entry, sun_direction: Vector3, initialize: bool = false) -> void:
	if not entry.active or not entry.uniform_set.is_valid(): return
	if not sun_direction.is_equal_approx(_sun_field_direction):
		var variant_constants = PackedFloat32Array([sun_direction.x,sun_direction.y,sun_direction.z,LightloomTreeGeometry.DISPLAY_SCALE,
			_variant_atlas_size.x,_variant_atlas_size.y,_variant_count,3.0]).to_byte_array()
		var variant_list = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(variant_list,_pipeline)
		_rd.compute_list_bind_uniform_set(variant_list,entry.uniform_set,0)
		_rd.compute_list_bind_uniform_set(variant_list,_footprint_set,1)
		_rd.compute_list_set_push_constant(variant_list,variant_constants,variant_constants.size())
		_rd.compute_list_dispatch(variant_list,ceili(_variant_max_size.x/8.0),ceili(_variant_max_size.y/8.0),_variant_count)
		_rd.compute_list_end()
		_sun_field_direction = sun_direction
	var list = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list,_pipeline)
	_rd.compute_list_bind_uniform_set(list,entry.uniform_set,0)
	_rd.compute_list_bind_uniform_set(list,_footprint_set,1)
	for mode in ([0.0,1.0,2.0,4.0] if initialize else [2.0,4.0]):
		var constants = PackedFloat32Array([sun_direction.x,sun_direction.y,sun_direction.z,LightloomTreeGeometry.DISPLAY_SCALE,
			entry.size.x,entry.size.y,entry.count,mode]).to_byte_array()
		_rd.compute_list_set_push_constant(list,constants,constants.size())
		_rd.compute_list_dispatch(list,ceili(entry.max_size.x/8.0),ceili(entry.max_size.y/8.0),entry.count)
		if mode < 4.0: _rd.compute_list_add_barrier(list)
	_rd.compute_list_end()
	dispatches += 1

func _update_gpu(active: Array[Entry], sun_direction: Vector3) -> void:
	for entry in active:
		_dispatch_gpu(entry,sun_direction)
		if not entry.ready: _activate.call_deferred(entry)

func _free_entry_gpu(entry: Entry) -> void:
	entry.probes.texture_rd_rid = RID()
	entry.visibility.texture_rd_rid = RID()
	for rid in [entry.uniform_set,entry.probe_rid,entry.visibility_rid,entry.ray_field,entry.buffer_rid]:
		if rid.is_valid(): _rd.free_rid(rid)
	entry.uniform_set = RID()
	entry.probe_rid = RID()
	entry.visibility_rid = RID()
	entry.ray_field = RID()
	entry.buffer_rid = RID()

func _free_gpu() -> void:
	if not _rd: return
	for rid in [_footprint_set,_footprint,_shader,_shapes,_sampler,_sun_fields]:
		if rid.is_valid(): _rd.free_rid(rid)
	_footprint_set = RID()
	_footprint = RID()
	_capacity = 0
	_shader = RID()
	_pipeline = RID()
	_shapes = RID()
	_sampler = RID()
	_sun_fields = RID()
	_sun_field_direction = Vector3.ZERO
