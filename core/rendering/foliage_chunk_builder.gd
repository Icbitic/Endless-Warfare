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
const PATCH_CELLS = 4
const PATCH_SIZE = SIZE / PATCH_CELLS + 1
const COVER_MARGIN = 2
const COVER_SIZE = SIZE + COVER_MARGIN * 2
# In the signed shore texture one cell of grass can overhang the bank
# by half a cell at the root and nearly another cell at a windblown tip.
const SHORT_GRASS_BANK = int((0.5 - 1.5 / (WaterSurfaceBuilder.REACH * 2.0)) * 255.0)
const GRASS_ROOTS_PER_CELL = 8
const MAX_GRASS_INSTANCES = SIZE * SIZE * GRASS_ROOTS_PER_CELL

static func build(cells: Array[PackedInt32Array], coords: Vector2i, visuals: TileVisuals, seed_value: int, profiles: PackedByteArray, canopy_neighbours: Dictionary = {}, details: Array[Dictionary] = [], shore_field: PackedByteArray = PackedByteArray(), climate: bool = false, climate_offset: Vector2i = Vector2i.ZERO, source: WorldData = null, layout: MeshObjectBuilder.Layout = null, masks: Array = [], windows: Dictionary = {}) -> Dictionary:
	var density_limit = 0.0
	var climate_density = 1.0
	# Short meadow blades should graze the outer edge of a wall shadow.
	var climate_height = 0.72
	if climate:
		var normal = WorldClimate.normals(Vector2(coords*SIZE+climate_offset)+Vector2.ONE*16.0,source.climate_seed if source != null else seed_value)
		if normal.region == WorldClimate.Region.POLAR:
			climate_density = 0.12
			climate_height *= 0.45
		elif normal.region == WorldClimate.Region.COLD:
			climate_density = 0.55
			climate_height *= 0.65
		elif normal.region == WorldClimate.Region.SUBTROPICAL:
			climate_density = lerpf(0.4,0.9,smoothstep(0.38,0.68,normal.moisture))
	for tile in visuals.grass_tiles:
		density_limit = maxf(density_limit, visuals.grass_density(tile))
	var objects = ObjectShadowBuilder.build(cells, coords, visuals, seed_value, windows)
	var meshes = MeshObjectBuilder.build(cells, coords, visuals, seed_value, canopy_neighbours.get("spans", {}), details, source, layout)
	var reflection_field = shore_field if visuals.mesh_objects.prop_batch.enabled else PackedByteArray()
	var result = {"grass": PackedFloat32Array(), "count": 0,
		"casters": objects.casters, "sprite_casters": objects.sprites,
		"bushes": objects.bushes, "box_bounds": objects.box_bounds,
		"bush_solids": objects.bush_solids, "bush_bounds": objects.bush_bounds,
		"meshes": meshes, "mesh_reflections": WoodlandPropBatch.reflection_buffers(meshes, visuals.mesh_objects.batches, reflection_field),
		"prop_batches": visuals.mesh_objects.prop_batch.build(meshes, visuals.mesh_objects.batches, shore_field),
		"canopy_neighbours": canopy_neighbours,
		"woodland_details": details.filter(func(detail): return WorldData.chunk_at(detail.cell) == coords)}
	if masks.is_empty() and not Array(visuals.grass_tiles).any(func(tile): return cells[0].has(tile)):
		return result
	# Integer lattice corners keep density continuous across negative/distant
	# chunks, independently of the bounded cosmetic animation coordinates.
	var patches = PackedFloat64Array()
	patches.resize(PATCH_SIZE * PATCH_SIZE)
	for y in range(PATCH_SIZE):
		for x in range(PATCH_SIZE):
			var lattice = coords * (SIZE / PATCH_CELLS) + Vector2i(x, y)
			patches[y * PATCH_SIZE + x] = _hash(lattice.x, lattice.y, seed_value + 9143) / 2147483647.0
	var origin = coords * SIZE
	var cover_origin = origin - Vector2i.ONE * COVER_MARGIN
	var painted_cover = visuals.meadow_pattern.cover_cells(cover_origin, COVER_SIZE, seed_value)
	if masks.is_empty():
		# Direct foliage studies also run without a ground mesh.
		masks = []
		masks.resize((SIZE + 1) * (SIZE + 1))
		for y in range(-1, SIZE):
			for x in range(-1, SIZE):
				var index = (y + 1) * STRIDE + x + 1
				var profile = int(profiles[index]) | (int(profiles[index + 1]) << 1)
				profile |= (int(profiles[index + STRIDE]) << 2) | (int(profiles[index + STRIDE + 1]) << 3)
				var key = visuals.terrain_key(cells[0][index], cells[0][index + 1], cells[0][index + STRIDE], cells[0][index + STRIDE + 1], profile)
				masks[(y + 1) * (SIZE + 1) + x + 1] = visuals.grass_mask(visuals.material_region(key, coords * SIZE + Vector2i(x, y)))
	# One native pass tests all blade roots against the exact terrain texels.
	var fields = PackedFloat64Array()
	fields.resize(SIZE * SIZE * 3)
	var roads = cells[WorldTypes.Layer.PATH]
	var floors = cells[WorldTypes.Layer.FLOOR]
	var fences = cells[WorldTypes.Layer.FENCE]
	var walls = cells[WorldTypes.Layer.WALL]
	var chunk: WorldChunkData = source.chunks.get(coords) if source else null
	var yard = chunk.settlement if chunk else PackedByteArray()
	for y in range(SIZE):
		for x in range(SIZE):
			var index = (y + 1) * STRIDE + x + 1
			# Blades project up-screen. Keep the paving and the foundation
			# course clear, including where the next row is across a seam.
			var behind = index - STRIDE
			if walls[index] >= 0 or floors[index] >= 0 or roads[index] >= 0 or fences[index] >= 0:
				continue
			if walls[behind] >= 0 or floors[behind] >= 0 or roads[behind] >= 0:
				continue
			if not yard.is_empty() and yard[WorldChunkData.Settlement.CELLS + y * SIZE + x]:
				continue
			var density = visuals.grass_density(cells[0][index])*climate_density
			# Dense shrub crowns cover their own ground. Tall tufts growing through
			# that footprint fragment the short crown and its pixel-art contour.
			if visuals.spatial_bush(cells[WorldTypes.Layer.PLANT][index]):
				density = 0.0
			if density <= 0.0:
				continue
			var base = (y / PATCH_CELLS) * PATCH_SIZE + x / PATCH_CELLS
			var fraction = Vector2(x % PATCH_CELLS, y % PATCH_CELLS) / PATCH_CELLS
			fraction = fraction * fraction * (Vector2.ONE * 3.0 - fraction * 2.0)
			var patch = lerpf(lerpf(patches[base], patches[base + 1], fraction.x),
				lerpf(patches[base + PATCH_SIZE], patches[base + PATCH_SIZE + 1], fraction.x), fraction.y)
			# Grow most of the visible clumps within the painted grass patches.
			# The independent lattice also varies planting inside each patch.
			var painted = painted_cover[(y + COVER_MARGIN) * COVER_SIZE + x + COVER_MARGIN]
			patch = lerpf(patch, painted, 0.7)
			var cover = smoothstep(0.24, 0.74, patch)
			var at = (y * SIZE + x) * 3
			if shore_field.is_empty() or shore_field[index * 4 + 1] < SHORT_GRASS_BANK:
				fields[at] = density
			fields[at + 1] = patch
			fields[at + 2] = cover
	var grass = ChunkMeshBuffer.grass_instances(origin, seed_value, climate_height, fields, masks)
	result.grass = grass
	result.count = grass.size() / INSTANCE_FLOATS
	return result

static func ground_arrays(source: Array, kernel: RenderKernel) -> Array:
	return kernel.project_mesh(source, 0)

static func _hash(x: int, y: int, salt: int) -> int:
	var value = (x * 73856093 ^ y * 19349663 ^ salt * 83492791) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return value ^ (value >> 16)

static func reflection_arrays(source: Array, kernel: RenderKernel) -> Array:
	return kernel.project_mesh(source, 2)

static func animation_origin(coords: Vector2i) -> Vector2i:
	# Cosmetic phases repeat, while geography uses full integer coordinates.
	return Vector2i(posmod(coords.x, 256), posmod(coords.y, 256)) * PIXELS

static func plant_arrays(source: Array, kernel: RenderKernel) -> Array:
	return kernel.project_mesh(source, 1)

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
