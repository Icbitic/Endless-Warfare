class_name ChunkCodec
extends RefCounted

const MAX_RAW = 256 * 1024

static func encode(chunk: WorldChunkData) -> Dictionary:
	var objects = []
	for p in chunk.objects:
		objects.append([p.x, p.y, p.z, chunk.objects[p]])
	var elevation = chunk.elevation
	if elevation.is_empty():
		elevation = PackedFloat32Array()
		elevation.resize(1024)
		for i in range(1024):
			elevation[i] = -1.0 if chunk.terrain[i] == WorldTypes.Tile.WATER else 1.0
	var data = {"terrain": chunk.terrain, "elevation": elevation, "water_bodies": chunk.water_bodies, "objects": objects}
	if not chunk.settlement.is_empty(): data.settlement = chunk.settlement
	var bytes = var_to_bytes(data)
	assert(bytes.size() <= MAX_RAW)
	return {"size": bytes.size(), "hash": bytes.hex_encode().sha256_text(),
		"data": Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))}

static func decode(record: Variant) -> WorldChunkData:
	if not record is Dictionary or record.size() != 3 or not DataChecks.integer(record.get("size"), 1, MAX_RAW):
		return null
	if not record.get("data") is String or record.data.length() > MAX_RAW * 2 or not record.get("hash") is String:
		return null
	var packed = Marshalls.base64_to_raw(record.data)
	var bytes = packed.decompress(int(record.size), FileAccess.COMPRESSION_ZSTD)
	if bytes.size() != int(record.size) or bytes.hex_encode().sha256_text() != record.hash:
		return null
	# Object instantiation is explicitly disabled for network data.
	var value: Variant = bytes_to_var(bytes)
	if not value is Dictionary or value.size() != 4 + int(value.has("settlement")) or not value.get("terrain") is PackedInt32Array or not value.get("elevation") is PackedFloat32Array or not value.get("water_bodies") is PackedByteArray or not value.get("objects") is Array:
		return null
	if value.terrain.size() != 1024 or value.elevation.size() != 1024 or value.water_bodies.size() != 1024 or value.objects.size() > 1024 * (WorldTypes.LAYER_COUNT - 1):
		return null
	var catalog = ContentCatalog.built_in()
	for tile in value.terrain:
		if catalog.layer_for(tile) != 0:
			return null
	for depth in value.elevation:
		if not is_finite(depth) or absf(depth) > 10000.0:
			return null
	for body in value.water_bodies:
		if body > WorldTypes.WaterBody.POND:
			return null
	var chunk = WorldChunkData.new()
	chunk.terrain = value.terrain
	chunk.elevation = value.elevation
	chunk.water_bodies = value.water_bodies
	if value.has("settlement"):
		if not WorldChunkData.Settlement.valid(value.settlement): return null
		chunk.settlement = value.settlement
	for entry in value.objects:
		if not entry is Array or entry.size() != 4 or not DataChecks.integer(entry[0], 0, 31) or not DataChecks.integer(entry[1], 0, 31) or not DataChecks.integer(entry[2], 1, WorldTypes.LAYER_COUNT - 1) or not DataChecks.integer(entry[3], 0, catalog.count() - 1):
			return null
		var p = Vector3i(entry[0], entry[1], entry[2])
		if catalog.layer_for(int(entry[3])) != p.z or chunk.objects.has(p):
			return null
		chunk.objects[p] = int(entry[3])
	return chunk

static func copy_with_edits(base: WorldChunkData, coords: Vector2i, edits: Dictionary) -> WorldChunkData:
	var chunk = WorldChunkData.new()
	chunk.terrain = base.terrain.duplicate()
	chunk.elevation = base.elevation.duplicate()
	chunk.water_bodies = base.water_bodies.duplicate()
	chunk.settlement = base.settlement.duplicate()
	chunk.objects = base.objects.duplicate()
	for key in edits:
		var p = key.split(":")
		var cell = Vector2i(int(p[0]), int(p[1]))
		if WorldData.chunk_at(cell) == coords:
			chunk.set_cell(cell - coords * 32, int(p[2]), int(edits[key]))
	return chunk
