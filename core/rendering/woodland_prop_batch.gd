class_name WoodlandPropBatch
extends RefCounted

# Preserve the per-pixel geometry and lighting probes, but share pigment/data
# atlases and concatenate static props into three surfaces per chunk. Workers
# consume CPU arrays captured here; they never read a live Mesh or GPU texture.
var enabled = true
var analytic_shadows = RenderingServer.get_current_rendering_method() == "forward_plus"
var shadow_material: ShaderMaterial
var sources: Array[Dictionary] = []
var material: ShaderMaterial

func register(bundle: Dictionary) -> int:
	var source: ShaderMaterial = bundle.material
	var art: Image = source.get_shader_parameter("prop_art").get_image()
	var visible: Array = bundle.visible.surface_get_arrays(0)
	var shadow: Array = bundle.shadow.surface_get_arrays(0)
	sources.append({"art": art, "visible": visible, "shadow": shadow,
		"side": int(source.get_shader_parameter("prop_side")),
		"motion": int(source.get_shader_parameter("prop_motion_mode")),
		"ink": source.get_shader_parameter("prop_ink"),
		"well": source.get_shader_parameter("prop_light_well"),
		"surface": int(source.get_shader_parameter("prop_surface")),
		"count": int(source.get_shader_parameter("object_lobe_count")),
		"centers": source.get_shader_parameter("object_lobes"),
		"radii": source.get_shader_parameter("object_lobe_radii")})
	return sources.size() - 1

func finish() -> void:
	shadow_material = ShaderMaterial.new()
	shadow_material.shader = preload("res://core/rendering/ellipsoid_shadow.gdshader")
	if sources.is_empty(): return
	# Store small plants and large landmarks at their native dimensions.
	# Keep the source order stable for the instance and shadow buffers.
	var sizes: Array[Vector2i] = []
	for source in sources: sizes.append(source.art.get_size())
	var layout = LightloomReceiverCache.pack_native_rects(sizes)
	var atlas = Image.create(layout.size.x, layout.size.y, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	var surfaces = Image.create(atlas.get_width(), atlas.get_height(), false, Image.FORMAT_RGBAF)
	surfaces.fill(Color.TRANSPARENT)
	var shapes = Image.create(20, sources.size(), false, Image.FORMAT_RGBAF)
	shapes.fill(Color.TRANSPARENT)
	for index in range(sources.size()):
		var source: Dictionary = sources[index]
		var art: Image = source.art.duplicate()
		art.convert(Image.FORMAT_RGBA8)
		var origin: Vector2i = layout.origins[index]
		source.origin = origin
		atlas.blit_rect(art, Rect2i(Vector2i.ZERO, art.get_size()), origin)
		source.paint = _paint_rows(art, source, surfaces, origin)
		shapes.set_pixel(0, index, Color(origin.x, origin.y, source.surface, source.count))
		shapes.set_pixel(19, index, Color(source.side, source.motion, origin.x, origin.y))
		var ink: Vector4 = source.ink
		shapes.set_pixel(1, index, Color(ink.x,ink.y,ink.z,ink.w))
		# Slot 18 holds the light aperture of a lantern or oven.
		var well: Vector4 = source.well
		if well.w > 0.0:
			shapes.set_pixel(18, index, Color(well.x, well.y, well.z, well.w))
		for lobe in range(source.count):
			var center: Vector4 = source.centers[lobe]
			var radius: Vector4 = source.radii[lobe]
			shapes.set_pixel(2 + lobe * 2, index, Color(center.x, center.y, center.z, center.w))
			shapes.set_pixel(3 + lobe * 2, index, Color(radius.x, radius.y, radius.z, radius.w))
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/woodland_prop_batch.gdshader")
	material.set_shader_parameter("prop_atlas", ImageTexture.create_from_image(atlas))
	material.set_shader_parameter("prop_surfaces", ImageTexture.create_from_image(surfaces))
	material.set_shader_parameter("prop_pixel_size", 1.0 / WorldTypes.PIXELS_PER_UNIT)
	material.set_shader_parameter("prop_shapes", ImageTexture.create_from_image(shapes))

# In the upright view, each connected row can share a quad. The atlas
# retains the fitted normal and height for each native light receiver. Dry
# reflections see the relief from below, so they keep the individual quads.
static func _paint_rows(art: Image, source: Dictionary, surfaces: Image, origin: Vector2i) -> Array:
	var points: PackedVector3Array = source.visible[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = source.visible[Mesh.ARRAY_NORMAL]
	var output = Buffer.new()
	# Only wings and hanging cloth can change direction within a row.
	var cuts = PackedByteArray()
	cuts.resize(art.get_width() + 1)
	if source.motion in [1, 2, 12]: cuts.fill(1)
	var vertex = 0
	for y in art.get_height():
		var x = 0
		while x < art.get_width():
			if art.get_pixel(x, y).a < 0.5:
				x += 1
				continue
			var start = x
			var first = vertex
			while x < art.get_width() and art.get_pixel(x, y).a >= 0.5:
				var n = normals[vertex]
				surfaces.set_pixelv(origin + Vector2i(x, y), Color(n.x, n.y, n.z, points[vertex].y))
				vertex += 4
				x += 1
				if cuts[x]: break
			for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]:
				output.vertices.append(points[first])
				output.uv.append(Vector2(corner.x * (x - start), corner.y))
				output.limits.append(Vector2(x - start - 1, 0))
	assert(vertex == points.size())
	return output.finish()

# Every visible pixel, including a reflected one, reads its fitted normal
# from the atlas. Shadow shapes use only their geometric parameters. No
# per-vertex normal or tangent needs packing during chunk installation.
class Buffer:
	var vertices = PackedVector3Array()
	var uv = PackedVector2Array()
	var limits = PackedVector2Array()
	var custom0 = PackedFloat32Array()
	var custom1 = PackedFloat32Array()
	var indices = PackedInt32Array()
	var roots = AABB()
	var longest_side = 0

	func include_root(root: Vector3, side: int) -> void:
		longest_side = maxi(longest_side, side)
		roots = AABB(root, Vector3.ZERO) if vertices.is_empty() else roots.expand(root)

	func paint_bounds() -> AABB:
		# Roots are shader attributes, invisible to automatic mesh bounds.
		# Allow a full native sprite in either projection and the longest
		# visitor flight (ten texels plus the moving tip of a wing).
		return roots.grow((longest_side + 12.0) / WorldTypes.PIXELS_PER_UNIT)

	func finish() -> Array:
		if vertices.is_empty(): return []
		var arrays = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		# Only the fallback volume casters have arbitrary topology.
		arrays[Mesh.ARRAY_INDEX] = ChunkMeshBuffer.quad_indices(vertices.size()) if indices.is_empty() else indices
		if not uv.is_empty(): arrays[Mesh.ARRAY_TEX_UV] = uv
		if not limits.is_empty(): arrays[Mesh.ARRAY_TEX_UV2] = limits
		if not custom0.is_empty(): arrays[Mesh.ARRAY_CUSTOM0] = custom0
		if not custom1.is_empty(): arrays[Mesh.ARRAY_CUSTOM1] = custom1
		return arrays

static func _repeat(header: PackedFloat32Array, count: int) -> PackedFloat32Array:
	# Native bulk copies avoid a GDScript assignment for every vertex channel.
	if count <= 0: return PackedFloat32Array()
	var result = header.duplicate()
	var copies = 1
	while copies * 2 <= count:
		result.append_array(result)
		copies *= 2
	if copies < count: result.append_array(result.slice(0, (count - copies) * header.size()))
	return result

static func _supported(buffer: PackedFloat32Array, basis_scale: float = 1.0, allow_height_offset: bool = false) -> bool:
	# Current detail presets are static, unit-basis, cell-anchored objects. A
	# future rotated/scaled preset keeps the ordinary instanced fallback.
	return ChunkMeshBuffer.upright_instances(buffer, basis_scale, allow_height_offset)

static func can_reflect(part: Dictionary, instances: PackedFloat32Array, offset: int, shore_field: PackedByteArray) -> bool:
	if shore_field.is_empty() or instances[offset + 7] != 0.0: return true
	# The mesh extent scales with the tree. The margin for shoreline smoothing,
	# the root anchor, wave wash and refraction stays fixed in world units.
	if not part.has("reflection_extent"): return true
	var scale = instances[offset]
	if scale <= 0.0 or scale > 1.0: return true
	for axis in range(3):
		for component in range(3):
			if instances[offset + axis * 4 + component] != (scale if axis == component else 0.0): return true
	var x = roundi((instances[offset + 3] - 4.0) / 8.0)
	var y = roundi((instances[offset + 11] / FoliageChunkBuilder.GROUND_SCALE - 8.0) / 8.0)
	if x < 0 or y < 0 or x >= 32 or y >= 32: return true
	var address = ((y + 1) * WaterSurfaceBuilder.FIELD_SIZE + x + 1) * 4 + 1
	var distance = (shore_field[address] / 255.0 - 0.5) * 224.0
	var reach = float(part.reflection_extent) * scale + 32.0
	return distance >= -reach

static func reflection_buffers(buffers: Array[PackedFloat32Array], batches: Array[Dictionary], shore_field: PackedByteArray) -> Array[PackedFloat32Array]:
	var result: Array[PackedFloat32Array] = []
	result.resize(buffers.size())
	for index in range(buffers.size()):
		if not batches[index].get("water_reflection", true) or batches[index].shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY: continue
		var source = buffers[index]
		for offset in range(0, source.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
			if can_reflect(batches[index], source, offset, shore_field):
				result[index].append_array(source.slice(offset, offset + FoliageChunkBuilder.INSTANCE_FLOATS))
	return result

func build(buffers: Array[PackedFloat32Array], batches: Array[Dictionary], shore_field: PackedByteArray = PackedByteArray()) -> Dictionary:
	if not enabled or sources.is_empty(): return {}
	var visible = Buffer.new()
	var reflecting = Buffer.new()
	var casters = Buffer.new()
	var impostors = Buffer.new()
	var handled = {}
	for index in range(buffers.size()):
		var instances: PackedFloat32Array = buffers[index]
		var part: Dictionary = batches[index]
		if instances.is_empty(): continue
		# The fitted wood and small props cast the same analytic lobes.
		# Store each root and scale separately. Projecting a pre-transformed
		# centre can put a shadow on the other side of a texel boundary.
		var analytic = analytic_shadows and part.has("impostor_arrays")
		var wood = analytic and part.get("role") == "trunk_shadow"
		if not _supported(instances, 0.0 if wood else 1.0, true): continue
		if wood or part.get("static_caster", false):
			var target = impostors if analytic else casters
			var source: Array = part.impostor_arrays if analytic else part.caster_arrays
			var vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
			for offset in range(0, instances.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
				var root = Vector3(instances[offset + 3], instances[offset + 7], instances[offset + 11])
				if analytic:
					target.vertices.append_array(vertices)
					target.uv.append_array(source[Mesh.ARRAY_TEX_UV])
					target.custom0.append_array(source[Mesh.ARRAY_CUSTOM0])
					target.custom1.append_array(_repeat(PackedFloat32Array([root.x, root.y, root.z, instances[offset]]), vertices.size()))
				else:
					var first = target.vertices.size()
					target.vertices.append_array(Transform3D(Basis.IDENTITY, root) * vertices)
					for vertex in indices: target.indices.append(first + vertex)
			handled[index] = true
			continue
		if not part.has("prop_variant"): continue
		var variant: int = part.prop_variant
		var side: int = sources[variant].side
		var paint: Array = sources[variant].paint
		for offset in range(0, instances.size(), FoliageChunkBuilder.INSTANCE_FLOATS):
			var root_data = PackedFloat32Array([instances[offset + 3], instances[offset + 11], variant, instances[offset + 12]])
			var light_data = PackedFloat32Array([instances[offset + 13] * 32.0, instances[offset + 14], instances[offset + 15], instances[offset + 7]])
			var targets = [visible]
			if part.get("water_reflection", true) and can_reflect(part, instances, offset, shore_field): targets.append(reflecting)
			for target: Buffer in targets:
				target.include_root(Vector3(root_data[0], light_data[3], root_data[1]), side)
				var source: Array = paint if target == visible else sources[variant].visible
				var vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
				if target == visible: target.limits.append_array(source[Mesh.ARRAY_TEX_UV2])
				target.vertices.append_array(vertices)
				target.uv.append_array(source[Mesh.ARRAY_TEX_UV])
				target.custom0.append_array(_repeat(root_data, vertices.size()))
				target.custom1.append_array(_repeat(light_data, vertices.size()))
		handled[index] = true
	return {"handled": handled, "visible": visible.finish(), "reflecting": reflecting.finish(),
		"bounds": {"visible": visible.paint_bounds(), "reflecting": reflecting.paint_bounds()},
		"shadow": casters.finish(), "shadow_impostors": impostors.finish()}
