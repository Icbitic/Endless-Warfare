class_name RegionFixture
extends RefCounted

# Offline authoring/test convenience. Runtime streaming installs individual
# host snapshots and has no region lifecycle or persistent client overlays.
static func install(world: WorldData, generated: Dictionary) -> void:
	assert(generated.error == OK)
	for coords in generated.chunks:
		world.install_chunk(coords, generated.chunks[coords])

static func unload(world: WorldData, region: Vector2i) -> void:
	var area = ProceduralTerrain.region_rect(region)
	for coords in world.chunks.keys():
		if area.has_point(coords * WorldTypes.CHUNK_SIZE):
			world.unload_chunk(coords)
