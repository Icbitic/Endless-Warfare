class_name LightloomTreeGeometry
extends RefCounted

const AUTHOR_NATIVE_SIDE = 40
const DISPLAY_NATIVE_SIDE = 40
const DISPLAY_SCALE = 1.0 / WorldTypes.PIXELS_PER_UNIT
const RECEIVER_DEPTH_RANGE = 128.0
const SpriteShadow = preload("res://core/rendering/sprite_shadow.gd")

# One named bundle owns its artwork, receiving depths, and closed volumes.
# Appearance comes from lighting assets; normals do not recolour the sprite.
static func from_sprite(manifest_path: String, cell_pixels: int) -> Dictionary:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	var geometry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry))
	var size = Vector2i(manifest.native_size[0], manifest.native_size[1])
	var width = size.x
	var height_pixels = size.y
	assert(manifest.schema_version == 1 and geometry.schema_version == 1)
	assert(manifest.id == geometry.tree_id and manifest.source_sha256 == geometry.source_sha256)
	if FileAccess.file_exists(manifest.art):
		assert(FileAccess.get_sha256(manifest.art) == geometry.source_sha256, "Geometry belongs to this exact sprite")
	assert(width >= 8 and width <= 256 and width % 2 == 0 and height_pixels >= 8 and height_pixels <= 256)
	assert(Vector2i(manifest.logical_cell_size[0], manifest.logical_cell_size[1]) == Vector2i.ONE * cell_pixels)
	assert(manifest.root == geometry.root and geometry.receiver_heights.size() == width * height_pixels)
	var art = image(manifest.art)
	assert(art.get_size() == size)
	if manifest.has("native_rgba_sha256"):
		art.convert(Image.FORMAT_RGBA8)
		var digest = HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(art.get_data())
		assert(digest.finish().hex_encode() == manifest.native_rgba_sha256, "Imported artwork preserves every native pixel")
	NativePixelGeometry.register_coverage(art, geometry)
	var surface = Image.create(width, height_pixels, false, Image.FORMAT_RGBAF)
	var receivers = Image.create(width, height_pixels, false, Image.FORMAT_RGBAF)
	# Keep the original range exactly for existing Groves. Taller physical
	# assets need more height storage, without changing their native pixel grid.
	var maximum_height = float(geometry.receiver_heights.max())
	assert(is_finite(maximum_height) and maximum_height < 2048.0)
	var depth_range = maxf(RECEIVER_DEPTH_RANGE,pow(2.0,ceil(log(maxf(1.0,maximum_height+1.0))/log(2.0))))
	var count = 0
	for y in range(height_pixels):
		for x in range(width):
			if art.get_pixel(x, y).a < 0.5:
				continue
			var height: float = geometry.receiver_heights[y * width + x]
			assert(is_finite(height) and height >= 0.0 and height < depth_range)
			var up = float(manifest.root[1]) - y - 0.5
			var z = (cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)) * height - up) / sin(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))
			var point = Vector3(x + 0.5 - float(manifest.root[0]),height,z)
			var normal = _surface_normal(point,int(geometry.receiver_material[y * width + x]),geometry.primitives)
			surface.set_pixel(x, y, Color(normal.x * 0.5 + 0.5,normal.y * 0.5 + 0.5,normal.z * 0.5 + 0.5,height / depth_range))
			receivers.set_pixel(x, y, Color(x + 0.5 - float(manifest.root[0]), height, z,
				geometry.receiver_material[y * width + x]))
			count += 1
	# Keep the shared fitted XYZ and number only the painted texels. Zero
	# marks a gap in the silhouette. The per-root cache skips these gaps.
	var centroids = Image.create(width, height_pixels, false, Image.FORMAT_RGBAF)
	var slot = 0
	for y in range(height_pixels):
		for x in range(width):
			var current = receivers.get_pixel(x, y)
			if current.a < 0.5: continue
			var position = Vector3.ZERO
			var total = 0.0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var sample_pixel = Vector2i(x + dx, y + dy)
					if not Rect2i(Vector2i.ZERO, size).has_point(sample_pixel): continue
					var sample = receivers.get_pixelv(sample_pixel)
					if sample.a < 0.5 or absf(sample.a - current.a) > 0.5: continue
					var weight = (2.0 if dx == 0 else 1.0) * (2.0 if dy == 0 else 1.0)
					position += Vector3(sample.r, sample.g, sample.b) * weight
					total += weight
			position /= total
			slot += 1
			centroids.set_pixel(x, y, Color(position.x, position.y, position.z, slot))
	assert(slot == count)
	var visible = NativePixelGeometry.pixels(art, surface, Vector2(manifest.root[0], manifest.root[1]), depth_range)
	var centers = PackedVector4Array()
	var radii = PackedVector4Array()
	var crown: Array = []
	var shadow_height = 0.0
	var contacts = SpriteShadow.feet(art, manifest.root[0])
	for shape: Dictionary in geometry.primitives:
		var center = Vector3(shape.center[0], shape.center[1], shape.center[2])
		var radius = Vector3(shape.radii[0], shape.radii[1], shape.radii[2])
		assert(radius.x > 0.0 and radius.y > 0.0 and radius.z > 0.0)
		centers.append(Vector4(center.x, center.y, center.z, 0.0))
		radii.append(Vector4(radius.x, radius.y, radius.z, 0.0))
		if shape.role == "crown":
			crown.append(shape)
			shadow_height = maxf(shadow_height, center.y + radius.y)
	var shape_count = centers.size()
	var bush: bool = manifest.get("name", "") in ["leafy-bush", "berry-bush"]
	# A shrub can have low fruit and an exposed cane between its leaf masses.
	assert(shape_count <= 8 and not crown.is_empty() and (bush or crown.size() == 3))
	centers.resize(8)
	radii.resize(8)
	var probe = {"centers": centers, "radii": radii, "count": shape_count}
	var reference = Vector3(manifest.reference_sun[0], manifest.reference_sun[1], manifest.reference_sun[2])
	var material = ShaderMaterial.new()
	material.shader = load(manifest.shader)
	material.set_shader_parameter("lightloom_native_size", size)
	material.set_shader_parameter("tree_art", ImageTexture.create_from_image(art))
	material.set_shader_parameter("tree_daylight_pigment", bool(manifest.get("daylight_pigment", false)))
	material.set_shader_parameter("reference_sun", reference)
	material.set_shader_parameter("object_sun", reference)
	material.set_shader_parameter("object_lobes", centers)
	material.set_shader_parameter("object_lobe_radii", radii)
	material.set_shader_parameter("object_lobe_count", shape_count)
	material.set_shader_parameter("object_pixel_root", Vector2(manifest.root[0], manifest.root[1]))
	material.set_shader_parameter("object_shadow_probe_padding", manifest.shadow_probe_padding_native)
	material.set_shader_parameter("lightloom_receiver_field", ImageTexture.create_from_image(receivers))
	material.set_shader_parameter("lightloom_shadow_centroids", ImageTexture.create_from_image(centroids))
	material.set_shader_parameter("lightloom_coherent_shadows", true)
	var tags: Array = geometry.receiver_material if geometry.get("fit", {}).get("native_mask", false) else []
	var crown_shadow = SpriteShadow.build(art, manifest.root[0], shadow_height, 1.0, tags)
	var crown_caster = ShaderMaterial.new()
	crown_caster.shader = preload("res://core/rendering/tree_canopy_shadow.gdshader")
	var ground = image(manifest.ground_ambient.texture)
	ground.convert(Image.FORMAT_L8)
	var origin = Vector2i(manifest.ground_ambient.origin[0], manifest.ground_ambient.origin[1])
	var ambient = {"rect": Rect2i(origin / ContactOcclusion.CANOPY_STRIDE, ground.get_size()), "values": ground.get_data()}
	ambient.make_read_only()
	return {"id": manifest.id, "manifest": manifest, "geometry": geometry, "native_size": size,
		"visible": visible, "material": material, "crown_caster": crown_caster, "shadow": crown_shadow,
		"reflection_normals": ImageTexture.create_from_image(surface),
		"probe": probe, "neighbour": CanopyNeighbours.compile(probe, 0.0),
		"contact": ContactOcclusion.compile(contacts), "ambient": ambient,
		"pixel_root": Vector2(manifest.root[0], manifest.root[1]), "opaque_pixels": count}

static func _surface_normal(point: Vector3, material: int, shapes: Array) -> Vector3:
	# The fitted receiver sits on its crown/trunk ellipsoid. Bake orientation
	# once so snow follows the existing volume without new runtime probes.
	var nearest = INF
	var normal = Vector3.UP
	for shape: Dictionary in shapes:
		if (shape.role == "crown") != (material == 1): continue
		var radius = Vector3(shape.radii[0],shape.radii[1],shape.radii[2])
		var offset = point - Vector3(shape.center[0],shape.center[1],shape.center[2])
		var distance = absf((offset / radius).length_squared() - 1.0)
		if distance < nearest:
			nearest = distance
			normal = (offset / (radius * radius)).normalized()
	return normal

static func image(path: String) -> Image:
	# Imported lossless textures also work inside an exported PCK.
	var texture: Texture2D = load(path)
	assert(texture != null, "Missing Lightloom texture: " + path)
	return texture.get_image()
