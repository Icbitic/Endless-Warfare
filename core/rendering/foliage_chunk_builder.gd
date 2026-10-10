class_name FoliageChunkBuilder
extends RefCounted

# Presentation coordinates: X is map X, Z is map Y, Y is foliage height.
# Stretching Z cancels the orthographic camera's foreshortening, so ground
# tiles and the existing 2D simulation still share exactly the same grid.
const CAMERA_PITCH = 55.0
const GROUND_SCALE = 1.2207745888 # 1 / sin(55 degrees)
const HEIGHT_SCALE = 1.7434467956 # 1 / cos(55 degrees)
const STRIDE = WorldTypes.CHUNK_SIZE + 2
const SIZE = WorldTypes.CHUNK_SIZE
const PIXELS = SIZE * WorldTypes.CELL_SIZE
const INSTANCE_FLOATS = 16 # Transform3D (12) plus custom data (4).

static func build(cells: Array[PackedInt32Array], coords: Vector2i, visuals: TileVisuals, seed_value: int, profiles: PackedByteArray) -> Dictionary:
	var grass = PackedFloat32Array()
	grass.resize(SIZE * SIZE * 2 * INSTANCE_FLOATS)
	var count = 0
	var objects = ObjectShadowBuilder.build(cells, coords, visuals, seed_value)
	var noise = FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = 0.0055
	var origin = animation_origin(coords)
	var masks: Array[PackedByteArray] = []
	masks.resize((SIZE + 1) * (SIZE + 1))
	for y in range(-1, SIZE):
		for x in range(-1, SIZE):
			var index = (y + 1) * STRIDE + x + 1
			var profile = int(profiles[index]) | (int(profiles[index + 1]) << 1)
			profile |= (int(profiles[index + STRIDE]) << 2) | (int(profiles[index + STRIDE + 1]) << 3)
			var key = visuals.terrain_key(cells[0][index], cells[0][index + 1], cells[0][index + STRIDE], cells[0][index + STRIDE + 1], profile)
			masks[(y + 1) * (SIZE + 1) + x + 1] = visuals.grass_mask(visuals.material_region(key, coords * SIZE + Vector2i(x, y)))
	for y in range(SIZE):
		for x in range(SIZE):
			var index = (y + 1) * STRIDE + x + 1
			var density = visuals.grass_density(cells[0][index])
			for layer in range(1, 5):
				if cells[layer][index] >= 0:
					density = 0.0
			if density <= 0.0:
				continue
			var patch = noise.get_noise_2d(origin.x + x * 8, origin.y + y * 8) * 0.5 + 0.5
			for point in range(2):
				var key = _hash(origin.x + x * 8, origin.y + y * 8, point + seed_value)
				var chance = float(key & 65535) / 65535.0
				# Broad contiguous meadows with short, open patches between them.
				if chance > density * (0.88 + patch * 0.12):
					continue
				var diagonal = _hash(origin.x + x * 8, origin.y + y * 8, seed_value) & 1
				var px = x * 8.0 + (point + 0.5) * 4.0 + (float((key >> 16) & 31) / 31.0 - 0.5) * 2.4
				var py = y * 8.0 + ((point ^ diagonal) + 0.5) * 4.0 + (float((key >> 21) & 31) / 31.0 - 0.5) * 2.4
				var dx = floori((px - 4.0) / 8.0)
				var dy = floori((py - 4.0) / 8.0)
				var mask = masks[(dy + 1) * (SIZE + 1) + dx + 1]
				if mask[(floori(py) - dy * 8 - 4) * 8 + floori(px) - dx * 8 - 4] == 0:
					continue
				var height = (4.5 + patch * 1.8 + chance * 0.65) * HEIGHT_SCALE
				var width = 3.6 + chance * 0.6
				var offset = count * INSTANCE_FLOATS
				_write_instance(grass, offset, Vector3(px, 0.08, py * GROUND_SCALE), Vector3(width, height, GROUND_SCALE), Vector4(chance, patch, float((key >> 8) & 255) / 255.0, 0.0))
				count += 1
	grass.resize(count * INSTANCE_FLOATS)
	return {"grass": grass, "count": count, "casters": objects.casters, "sprite_casters": objects.sprites, "bushes": objects.bushes}

static func ground_arrays(source: Array) -> Array:
	if source.is_empty():
		return []
	var arrays = source.duplicate()
	var input: PackedVector2Array = source[Mesh.ARRAY_VERTEX]
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	vertices.resize(input.size())
	normals.resize(input.size())
	for i in range(input.size()):
		# Keep authored layer order without coplanar depth fighting.
		var kind: float = source[Mesh.ARRAY_CUSTOM1][i * 4 + 3]
		var height = 0.0
		if kind == 9 or kind == 12: height = 0.06
		elif kind == 10: height = 0.12
		elif kind == 6: height = 0.18
		elif kind == 7: height = 0.24
		elif kind == 11: height = 0.03
		vertices[i] = Vector3(input[i].x, height, input[i].y * GROUND_SCALE)
		normals[i] = Vector3.UP
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	return arrays

static func _hash(x: int, y: int, salt: int) -> int:
	var value = (x * 73856093 ^ y * 19349663 ^ salt * 83492791) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return value ^ (value >> 16)

static func reflection_arrays(source: Array) -> Array:
	# Atlas walls/fences are ground quads in the main view. Their reflected
	# silhouettes stand at the sprite foot, matching the tall plant cards.
	# Bridge decks are low horizontal surfaces. Roads and floors never reflect.
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uvs = PackedVector2Array()
	var bounds = PackedFloat32Array()
	var motion = PackedFloat32Array()
	var indices = PackedInt32Array()
	var input: PackedVector2Array = source[Mesh.ARRAY_VERTEX]
	for first in range(0, input.size(), 4):
		var kind: float = source[Mesh.ARRAY_CUSTOM1][first * 4 + 3]
		if kind != 6.0 and kind != 7.0 and kind != 12.0:
			continue
		var offset = vertices.size()
		var root = input[first + 2].y
		for index in range(first, first + 4):
			vertices.append(Vector3(input[index].x, 0.10 if kind == 12.0 else (root - input[index].y) * HEIGHT_SCALE, input[index].y * GROUND_SCALE if kind == 12.0 else root * GROUND_SCALE))
			normals.append(Vector3.UP)
			uvs.append(source[Mesh.ARRAY_TEX_UV][index])
			bounds.append_array(source[Mesh.ARRAY_CUSTOM0].slice(index * 4, index * 4 + 4))
			motion.append_array(source[Mesh.ARRAY_CUSTOM1].slice(index * 4, index * 4 + 4))
		indices.append_array(PackedInt32Array([offset, offset + 1, offset + 2, offset, offset + 2, offset + 3]))
	if vertices.is_empty():
		return []
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = bounds
	arrays[Mesh.ARRAY_CUSTOM1] = motion
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays

static func animation_origin(coords: Vector2i) -> Vector2i:
	# Cosmetic phases repeat, while geography uses full integer coordinates.
	return Vector2i(posmod(coords.x, 256), posmod(coords.y, 256)) * PIXELS

static func plant_arrays(source: Array, coords: Vector2i, texture_size: Vector2) -> Array:
	if source.is_empty():
		return []
	var arrays = source.duplicate()
	var input: PackedVector2Array = source[Mesh.ARRAY_VERTEX]
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	vertices.resize(input.size())
	normals.resize(input.size())
	for i in range(input.size()):
		var region_height = (source[Mesh.ARRAY_CUSTOM0][i * 4 + 3] - source[Mesh.ARRAY_CUSTOM0][i * 4 + 1]) * texture_size.y
		var root = fposmod(source[Mesh.ARRAY_CUSTOM1][i * 4 + 1] + region_height - animation_origin(coords).y + 32768.0, 65536.0) - 32768.0
		# Vertical receiver cards project to exactly the original sprite quads.
		# Every clipped share uses the same root and real receiving height.
		vertices[i] = Vector3(input[i].x, (root - input[i].y) * HEIGHT_SCALE, root * GROUND_SCALE)
		normals[i] = Vector3.UP
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	return arrays

static func _append_instance(buffer: PackedFloat32Array, position: Vector3, scale_value: Vector3, custom: Vector4) -> void:
	var offset = buffer.size()
	buffer.resize(offset + INSTANCE_FLOATS)
	_write_instance(buffer, offset, position, scale_value, custom)

static func _write_instance(buffer: PackedFloat32Array, offset: int, position: Vector3, scale_value: Vector3, custom: Vector4) -> void:
	buffer[offset] = scale_value.x
	buffer[offset + 3] = position.x
	buffer[offset + 5] = scale_value.y
	buffer[offset + 7] = position.y
	buffer[offset + 10] = scale_value.z
	buffer[offset + 11] = position.z
	buffer[offset + 12] = custom.x
	buffer[offset + 13] = custom.y
	buffer[offset + 14] = custom.z
	buffer[offset + 15] = custom.w
