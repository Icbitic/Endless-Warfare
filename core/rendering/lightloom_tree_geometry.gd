class_name LightloomTreeGeometry
extends RefCounted

const AUTHOR_NATIVE_SIDE = 40
const DISPLAY_NATIVE_SIDE = 40
const DISPLAY_SCALE = 1.0 / WorldTypes.PIXELS_PER_UNIT
const RECEIVER_DEPTH_RANGE = 128.0
const CROWN_CONTOUR = 1.4

static func is_conifer(id: String) -> bool:
	return id.begins_with("temperate:conifer") or id.begins_with("biome:spruce")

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
	var trunk: Array = []
	var contacts: Array = []
	for shape: Dictionary in geometry.primitives:
		var center = Vector3(shape.center[0], shape.center[1], shape.center[2])
		var radius = Vector3(shape.radii[0], shape.radii[1], shape.radii[2])
		assert(radius.x > 0.0 and radius.y > 0.0 and radius.z > 0.0)
		centers.append(Vector4(center.x, center.y, center.z, 0.0))
		radii.append(Vector4(radius.x, radius.y, radius.z, 0.0))
		if shape.role == "crown":
			crown.append(shape)
		else:
			trunk.append(shape)
			contacts.append(AABB(center - radius, radius * 2.0))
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
	var crown_shadow: ArrayMesh
	if is_conifer(manifest.id):
		crown_shadow = _conifer_shadow(geometry, crown, trunk)
	elif manifest.id.begins_with("biome:palm"):
		crown_shadow = _palm_shadow(geometry, crown, trunk)
	else:
		crown_shadow = _volumes(crown, 1.0, CROWN_CONTOUR)
	var crown_caster = ShaderMaterial.new()
	crown_caster.shader = preload("res://core/rendering/tree_canopy_shadow.gdshader")
	var ground = image(manifest.ground_ambient.texture)
	ground.convert(Image.FORMAT_L8)
	var origin = Vector2i(manifest.ground_ambient.origin[0], manifest.ground_ambient.origin[1])
	var ambient = {"rect": Rect2i(origin / ContactOcclusion.CANOPY_STRIDE, ground.get_size()), "values": ground.get_data()}
	ambient.make_read_only()
	return {"id": manifest.id, "manifest": manifest, "geometry": geometry, "native_size": size,
		"visible": visible, "material": material, "crown_caster": crown_caster, "shadow": crown_shadow, "trunk_shadow": _volumes(trunk, 1.0, 0.0, crown),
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

# The independently fitted bark and leaf ellipsoids can miss one
# another in depth, even when they touch in the painted view. Choose
# a joint inside the nearest bough and grow one closed stem up to it.
static func stem_transform(scale: Vector3, center: Vector3, boughs: Array) -> Transform3D:
	var tip = center + Vector3.UP * scale.y
	var joint = tip
	var best = INF
	for bough: Dictionary in boughs:
		if bough.role != "crown": continue
		var c = Vector3(bough.center[0], bough.center[1], bough.center[2])
		var r = Vector3(bough.radii[0], bough.radii[1], bough.radii[2])
		# Keep the joint inside the notched edge of the crown
		# volume, including at very low sun angles.
		var seat = c + ((tip - c) / r).limit_length(0.55) * r
		var gap = seat.distance_squared_to(tip)
		if gap < best:
			best = gap
			joint = seat
	var foot = Vector3.DOWN * 0.5
	var axes = Basis(Vector3.RIGHT * scale.x, (joint - foot) * 0.5, Vector3.BACK * scale.z)
	return Transform3D(axes, (joint + foot) * 0.5)

static func _stem_joint(trunk: Array, boughs: Array) -> Vector3:
	for stem in trunk:
		if stem.role != "trunk": continue
		var scale = Vector3(stem.radii[0], stem.radii[1], stem.radii[2])
		var center = Vector3(stem.center[0], stem.center[1], stem.center[2])
		return stem_transform(scale, center, boughs) * Vector3.UP
	return Vector3.ZERO

# Sweep folded palm leaves from the same joint as the cast stem. Measure
# the spread and fullness in the painted crown, ignoring transparent margins.
static func _palm_shadow(geometry: Dictionary, boughs: Array, trunk: Array) -> ArrayMesh:
	var joint = _stem_joint(trunk, boughs)
	var high = joint.y
	var low = joint.y
	for bough in boughs:
		high = maxf(high, bough.center[1] + bough.radii[1])
		low = minf(low, bough.center[1] - bough.radii[1])
	var size = Vector2i(geometry.native_size[0], geometry.native_size[1])
	var left = size.x
	var right = 0
	var ink = 0
	for i in geometry.receiver_material.size():
		if geometry.receiver_material[i] == 1:
			left = mini(left, i % size.x)
			right = maxi(right, i % size.x + 1)
			ink += 1
	var span = 0.5 * (right - left)
	if span < 2.0: return _volumes(boughs, 1.0, CROWN_CONTOUR)
	var lean = clampf(geometry.root[0] + joint.x - (left + span), -span * 0.5, span * 0.5)
	var phase = 0.14 + lean / span
	var drop = minf(span, high - maxf(1.0, low))
	var fullness = clampf(ink / (span * span), 1.0, 1.95)
	var width = span * (0.16 + fullness * 0.12)
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()
	for leaf in 7:
		var angle = phase + leaf * TAU / 7
		var axis = Vector3(cos(angle), 0, sin(angle))
		var side = Vector3(-axis.z, 0, axis.x)
		var length = (span - lean * axis.x) * (0.93 + 0.12 * cos(leaf * 2.5))
		var crown = high - drop * (0.18 * (1.0 - cos(leaf * 2.47)))
		var tip = high - drop * (0.78 + 0.22 * sin(2.0 * angle + 1.0))
		# Ring distance along the leaf, ridge height and half-width.
		var rings = [Vector3(0.0, joint.y + 0.42, 1.0),
			Vector3(0.26, lerpf(joint.y, crown, 0.78), width * 0.68),
			Vector3(0.56, crown, width),
			Vector3(0.82, lerpf(crown, tip, 0.41), width * 0.78),
			Vector3(0.96, tip, 1.0)]
		var start = vertices.size()
		vertices.append(joint - axis)
		normals.append(-axis)
		for ring in rings:
			var center = joint + axis * length * ring.x + side * (width * ring.x * ring.x * 0.55)
			center.y = ring.y - ring.z * 0.42
			var first = vertices.size()
			for normal in [side, Vector3.UP, -side, Vector3.DOWN]:
				vertices.append(center + normal * ring.z * (1.0 if normal.y == 0 else 0.42))
				normals.append(normal)
			for j in 4:
				var a = first + j
				var b = first + (j + 1) % 4
				if first == start + 1:
					indices.append_array(PackedInt32Array([a, start, b]))
				else:
					indices.append_array(PackedInt32Array([a, a - 4, b, b, a - 4, b - 4]))
		var end = vertices.size()
		vertices.append((vertices[end - 4] + vertices[end - 2]) * 0.5 + axis * 0.75)
		normals.append(axis)
		for j in 4:
			indices.append_array(PackedInt32Array([end, end - 4 + j, end - 4 + (j + 1) % 4]))
	return NativePixelGeometry.volume_mesh(vertices, normals, indices)

# The three fitted ellipsoids supply physical height and depth. At grazing
# angles their silhouettes merge into a single oval. Measure the painted
# spread of the branches during export and give each tier a skirt of its own.
static func _conifer_shadow(geometry: Dictionary, boughs: Array, trunk: Array) -> ArrayMesh:
	var rows: Array[Vector3] = []
	var width = int(geometry.native_size[0])
	for y in int(geometry.native_size[1]):
		var left = width
		var right = -1
		var ink = 0
		for x in width:
			if geometry.receiver_material[y * width + x] != 1: continue
			left = mini(left, x)
			right = x
			ink += 1
		if ink > 0:
			# A sparse spray should cast less shade than a solid row of equal span.
			var radius = 0.5 * sqrt(ink * (right - left + 1))
			rows.append(Vector3((left + right + 1) * 0.5 - geometry.root[0], y, radius))
	if rows.size() < 2: return _volumes(boughs, 1.0, CROWN_CONTOUR)
	var tip = Vector3(rows.front().x, 0.0, 0.0)
	var bottom = INF
	for bough in boughs:
		bottom = minf(bottom, bough.center[1] - bough.radii[1])
		var high = bough.center[1] + bough.radii[1]
		if high > tip.y:
			tip.y = high
			tip.z = bough.center[2]
	var foot = Vector3.DOWN * 0.5
	var joint = _stem_joint(trunk, boughs)
	bottom = clampf(bottom, 0.25, joint.y - 0.5)
	var base = foot.lerp(joint, inverse_lerp(foot.y, joint.y, bottom))
	var tiers = clampi(roundi((tip.y - base.y) / 10.5), 2, 4)
	var spread: Array[Vector3] = []
	spread.resize(tiers)
	for row in rows:
		var t = inverse_lerp(rows.back().y, rows.front().y, row.y)
		var tier = mini(int(t * tiers), tiers - 1)
		if row.z > spread[tier].z: spread[tier] = row
	return _branch_mesh(base, tip, spread)

static func _branch_mesh(base: Vector3, tip: Vector3, spread: Array[Vector3]) -> ArrayMesh:
	# From the base to the leader, each pair gives height and radius as
	# fractions of the tier. Six branch ends alternate with six recesses.
	const PROFILE = [Vector2(0.0, 0.36), Vector2(0.19, 1.14), Vector2(0.54, 0.74), Vector2(0.90, 0.34)]
	const SIDES = 12
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()
	var step = (tip.y - base.y) / spread.size()
	for i in spread.size():
		var row = spread[i]
		for band in PROFILE.size():
			var peak = i == spread.size() - 1 and band == PROFILE.size() - 1
			var t = 1.0 if peak else (i + PROFILE[band].x) / spread.size()
			var center = base.lerp(tip, t)
			center.x = lerpf(base.x, row.x, smoothstep(0.0, 0.48, t))
			center.x = lerpf(center.x, tip.x, smoothstep(0.63, 1.0, t))
			var radius = 0.58 if peak else maxf(0.65, row.z * PROFILE[band].y)
			var first = vertices.size()
			for j in SIDES:
				var angle = j * TAU / SIDES + i * 0.22
				var normal = Vector3(cos(angle), 0.0, sin(angle))
				var point = center + normal * radius
				if band == 1:
					if j % 2: point -= normal * radius * 0.40
					point.y += step * ((0.14 if j % 2 else -0.10) + normal.x * 0.045)
				vertices.append(point)
				normals.append(Vector3.DOWN if first == 0 else (Vector3.UP if peak else normal))
				if first == 0: continue
				var a = first + j
				var b = first + (j + 1) % SIDES
				indices.append_array(PackedInt32Array([a, a - SIDES, b, b, a - SIDES, b - SIDES]))
	var end = vertices.size() - SIDES
	for j in range(1, SIDES - 1):
		indices.append_array(PackedInt32Array([0, j + 1, j, end, end + j, end + j + 1]))
	return NativePixelGeometry.volume_mesh(vertices, normals, indices)


static func _volumes(shapes: Array, units_per_pixel: float = 1.0, crown_contour: float = 0.0, boughs: Array = []) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()
	var sphere = SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 12
	sphere.rings = 6
	for shape: Dictionary in shapes:
		var scale = Vector3(shape.radii[0], shape.radii[1], shape.radii[2]) * units_per_pixel
		var center = Vector3(shape.center[0], shape.center[1], shape.center[2]) * units_per_pixel
		var first = vertices.size()
		var pose = Transform3D(Basis.from_scale(scale), center)
		if shape.role == "trunk" and not boughs.is_empty():
			pose = stem_transform(scale, center, boughs)
		NativePixelGeometry.append_volume(vertices, normals, indices, sphere, pose)
		if crown_contour <= 0.0:
			continue
		# Follow each tree's authored lobes. Small insets break up smooth
		# arcs without outlining the shadow or adding another draw pass.
		var inset = minf(crown_contour * units_per_pixel, scale[scale.min_axis_index()] * 0.25)
		for index in range(first, vertices.size()):
			var direction = (vertices[index] - center) / scale
			var leaf_edge = 0.5 + 0.5 * sin(direction.dot(Vector3(8.0, 5.0, -6.0))) * cos(direction.dot(Vector3(3.0, -7.0, 8.0)))
			var offset = vertices[index] - center - direction * (inset * leaf_edge)
			vertices[index] = center + offset
	return NativePixelGeometry.volume_mesh(vertices, normals, indices)

static func image(path: String) -> Image:
	# Imported lossless textures also work inside an exported PCK.
	var texture: Texture2D = load(path)
	assert(texture != null, "Missing Lightloom texture: " + path)
	return texture.get_image()
