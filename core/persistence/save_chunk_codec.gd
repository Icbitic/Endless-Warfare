class_name SaveChunkCodec
extends RefCounted

# Portable little-endian data, without Variant object deserialization.
const MAGIC = 0x31435745 # EWC1
const VERSION = 1
const CELLS = WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE
const MAX_OBJECTS = CELLS * 5
const HEADER_BYTES = 8
const OBJECT_BYTES = 6
const MAX_RAW_BYTES = HEADER_BYTES + CELLS * 2 + MAX_OBJECTS * OBJECT_BYTES

static func encode(terrain: PackedInt32Array, objects: Dictionary) -> PackedByteArray:
	var raw = PackedByteArray()
	raw.resize(HEADER_BYTES + CELLS * 2 + objects.size() * OBJECT_BYTES)
	raw.encode_u32(0, MAGIC)
	raw.encode_u16(4, VERSION)
	raw.encode_u16(6, objects.size())
	for i in range(CELLS):
		raw.encode_u16(HEADER_BYTES + i * 2, terrain[i])
	var positions = objects.keys()
	positions.sort_custom(func(a: Vector3i, b: Vector3i): return a.z * CELLS + a.y * 32 + a.x < b.z * CELLS + b.y * 32 + b.x)
	var offset = HEADER_BYTES + CELLS * 2
	for pos in positions:
		raw[offset] = pos.x
		raw[offset + 1] = pos.y
		raw[offset + 2] = pos.z
		raw[offset + 3] = 0
		raw.encode_u16(offset + 4, objects[pos])
		offset += OBJECT_BYTES
	return raw

static func decode(raw: PackedByteArray) -> Dictionary:
	if raw.size() < HEADER_BYTES + CELLS * 2 or raw.size() > MAX_RAW_BYTES or raw.decode_u32(0) != MAGIC:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid chunk header/length")
	if raw.decode_u16(4) != VERSION:
		return SaveService.failure(ERR_FILE_UNRECOGNIZED, "Unsupported chunk version")
	var count = raw.decode_u16(6)
	if count > MAX_OBJECTS or raw.size() != HEADER_BYTES + CELLS * 2 + count * OBJECT_BYTES:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid chunk record count")
	var terrain = PackedInt32Array()
	terrain.resize(CELLS)
	for i in range(CELLS):
		terrain[i] = raw.decode_u16(HEADER_BYTES + i * 2)
	var objects: Dictionary[Vector3i, int] = {}
	var offset = HEADER_BYTES + CELLS * 2
	for i in range(count):
		var pos = Vector3i(raw[offset], raw[offset + 1], raw[offset + 2])
		if objects.has(pos) or raw[offset + 3] != 0:
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid/duplicate binary object")
		objects[pos] = raw.decode_u16(offset + 4)
		offset += OBJECT_BYTES
	return {"error": OK, "terrain": terrain, "objects": objects}

static func pack(raw: PackedByteArray) -> Dictionary:
	var payload = raw.compress(FileAccess.COMPRESSION_ZSTD)
	return {"hash": digest(raw), "raw_size": raw.size(), "payload": payload, "payload_hash": digest(payload)}

static func unpack(hash: Variant, size: Variant, payload: Variant, maximum: int, payload_hash: Variant = null) -> Dictionary:
	if not hash is String or hash.length() != 64 or not hash.is_valid_hex_number(false) or not SaveService.integer(size, 1, maximum) or not payload is PackedByteArray or payload.is_empty() or payload.size() > maximum + 1024:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid save blob bounds")
	if payload_hash != null and (not payload_hash is String or digest(payload) != payload_hash):
		return SaveService.failure(ERR_FILE_CORRUPT, "Compressed save blob checksum mismatch")
	# The declared decompression size is checked before allocating memory.
	var raw: PackedByteArray = payload.decompress(int(size), FileAccess.COMPRESSION_ZSTD)
	if raw.size() != int(size) or digest(raw) != hash:
		return SaveService.failure(ERR_FILE_CORRUPT, "Save blob checksum mismatch")
	return {"error": OK, "raw": raw}

static func digest(raw: PackedByteArray) -> String:
	var context = HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(raw)
	return context.finish().hex_encode()
