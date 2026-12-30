class_name WaterSurfaceBuilder
extends RefCounted

# The native batch owns shoreline distances, bank surveys and categorical
# seabed filtering. Workers pass immutable chunk buffers, never a live world.
const HALO = 17
const REACH = 14.0
const INPUT_SIZE = WorldTypes.CHUNK_SIZE + HALO * 2
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 2
const MAX_DEPTH = 128.0

class Fields:
	var surface = PackedByteArray() # RG: depth/distance; B: basin; A: outlet direction.
	var coast = PackedByteArray() # RG: normal; A: local sand receiver.
	var seabed = PackedByteArray()
	var profiles = PackedByteArray()

static func build(world: WorldData, coords: Vector2i, kernel: RenderKernel) -> Fields:
	var chunks = []
	for y in range(coords.y - 1, coords.y + 2):
		for x in range(coords.x - 1, coords.x + 2):
			var address = Vector2i(x, y)
			if world.chunks.has(address):
				var chunk: WorldChunkData = world.chunks[address]
				chunks.append({"coords": address, "terrain": chunk.terrain, "elevation": chunk.elevation, "water_bodies": chunk.water_bodies})
	var data = kernel.water_fields(coords, chunks, world.water_survey())
	assert(not data.is_empty(), "Native water field assembly failed")
	var result = Fields.new()
	result.surface = data.surface
	result.coast = data.coast
	result.seabed = data.seabed
	result.profiles = data.profiles
	return result
