class_name ChunkCodec
extends RefCounted

# Little-endian f32 elevations, water bodies, ground, six object planes,
# optional finish and fixture planes, then one archipelago tradition byte.
const CELLS = 32 * 32
const EMPTY = 255
const RAW = 12 * CELLS + 1
const MAX_RAW = RAW + 2 * CELLS

static func _hash(bytes: PackedByteArray) -> String:
	var digest = HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty(): digest.update(bytes)
	return digest.finish().hex_encode()

static func encode(chunk: WorldChunkData) -> Dictionary:
	var elevation = chunk.elevation
	if elevation.is_empty():
		elevation = PackedFloat32Array()
		elevation.resize(CELLS)
		for i in CELLS:
			elevation[i] = -1.0 if chunk.terrain[i] == WorldTypes.Tile.WATER else 1.0
	var bytes = elevation.to_byte_array()
	bytes.append_array(chunk.water_bodies)
	bytes.append_array(PackedByteArray(Array(chunk.terrain)))
	var objects = PackedByteArray()
	objects.resize(6 * CELLS)
	objects.fill(EMPTY)
	for p in chunk.objects:
		objects[(p.z - 1) * CELLS + p.y * 32 + p.x] = chunk.objects[p]
	bytes.append_array(objects)
	bytes.append_array(chunk.settlement)
	bytes.append(chunk.tradition)
	return {"size": bytes.size(), "hash": _hash(bytes),
		"data": Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))}

static func decode(record: Variant) -> WorldChunkData:
	if not record is Dictionary or record.size() != 3 or not DataChecks.integer(record.get("size"), RAW, MAX_RAW):
		return null
	if int(record.size) not in [RAW, MAX_RAW] or not record.get("data") is String or record.data.length() > MAX_RAW * 2 or not record.get("hash") is String:
		return null
	var packed = Marshalls.base64_to_raw(record.data)
	var bytes = packed.decompress(int(record.size), FileAccess.COMPRESSION_ZSTD)
	if bytes.size() != int(record.size) or _hash(bytes) != record.hash:
		return null
	return unpack(bytes)

static func unpack(bytes: PackedByteArray) -> WorldChunkData:
	if bytes.size() not in [RAW, MAX_RAW]: return null
	var chunk := WorldChunkData.new()
	chunk.tradition = bytes[-1]
	if chunk.tradition > BuiltinContent.REGIONAL_MUSIC.size(): return null
	var elevation := bytes.slice(0, 4 * CELLS).to_float32_array()
	var water := bytes.slice(4 * CELLS, 5 * CELLS)
	var ground := PackedInt32Array(Array(bytes.slice(5 * CELLS, 6 * CELLS)))
	const LAYERS = BuiltinContent.LAYERS
	for i in CELLS:
		var depth := elevation[i]
		if not is_finite(depth) or absf(depth) > 10000.0 or water[i] > WorldTypes.WaterBody.POND:
			return null
		if ground[i] >= LAYERS.size() or LAYERS[ground[i]] != WorldTypes.Layer.TERRAIN:
			return null
	chunk.elevation = elevation
	chunk.water_bodies = water
	chunk.terrain = ground
	for layer in range(1, WorldTypes.LAYER_COUNT):
		var start := (5 + layer) * CELLS
		# Most terrain has no floors, fences, walls or roofs. Skip empty
		# planes in native code and validate every populated slot as usual.
		var plane := bytes.slice(start, start + CELLS)
		if plane.count(EMPTY) == CELLS: continue
		for i in CELLS:
			var id := plane[i]
			if id == EMPTY: continue
			if id >= LAYERS.size() or LAYERS[id] != layer: return null
			chunk.objects[Vector3i(i % 32, i / 32, layer)] = id
	if bytes.size() == MAX_RAW:
		chunk.settlement = bytes.slice(RAW - 1, MAX_RAW - 1)
		if not WorldChunkData.Settlement.valid(chunk.settlement): return null
	return chunk

static func copy_with_edits(base: WorldChunkData, coords: Vector2i, edits: Dictionary) -> WorldChunkData:
	var chunk = WorldChunkData.new()
	chunk.tradition = base.tradition
	chunk.terrain = base.terrain.duplicate()
	chunk.elevation = base.elevation
	chunk.landform_height = base.landform_height
	chunk.water_bodies = base.water_bodies.duplicate()
	chunk.settlement = base.settlement.duplicate()
	chunk.objects = base.objects.duplicate()
	for key in edits:
		var p = key.split(":")
		var cell = Vector2i(int(p[0]), int(p[1]))
		if WorldData.chunk_at(cell) == coords:
			chunk.set_cell(cell - coords * 32, int(p[2]), int(edits[key]))
	return chunk
