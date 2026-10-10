class_name ChunkMeshJob
extends RefCounted

const SIZE = WorldTypes.CHUNK_SIZE
const STRIDE = SIZE + 2
const FALLBACK_WALL_SHADOWS = [-1, 0, 2, 7, 1, 5, 3, 7]
var coords: Vector2i
var epoch: int
var version: int
var task_id: int = -1
var snapshot: WorldData
var visuals: TileVisuals
var ground: Array = []
var plants: Array = []
var ground_3d: Array = []
var plants_3d: Array = []
var reflections_3d: Array = []
var foliage: Dictionary = {}
var water: WaterSurfaceBuilder.Fields
var build_foliage: bool = true
var plant_count: int = 0
var cells: Array[PackedInt32Array] = []
var _bridge_halo: bool = false
# Instantiate the extension on the scheduling thread; only its pure, stateless
# distance transforms run on this job's worker.
var _water_kernel = TerrainKernel.new()

func build() -> void:
	var origin = coords * SIZE
	# Flatten immutable chunk snapshots including a one-cell neighbor halo.
	for layer in range(6):
		cells.append(_flatten_layer(origin, layer))
	water = WaterSurfaceBuilder.build(snapshot, coords, _water_kernel)
	var ground_builder = MeshBuilder.new(visuals.texture_size)
	var plant_builder = MeshBuilder.new(visuals.texture_size)
	_build_terrain(ground_builder, origin)
	for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT):
		for y in range(SIZE):
			for x in range(SIZE):
				var pos = origin + Vector2i(x, y)
				if not snapshot.contains(pos):
					continue
				var index = (y + 1) * STRIDE + x + 1
				var mask = 0
				var tile = cells[layer][index]
				if not visuals.has_tile(tile) or visuals.is_bridge(tile):
					continue
				if visuals.tile_connects(tile):
					var bit = 0
					for dy in range(-1, 2):
						for dx in range(-1, 2):
							if visuals.tiles_connect(tile, cells[layer][index + dy * STRIDE + dx]):
								mask |= 1 << bit
							bit += 1
				var texture_region = visuals.tile_region(tile, layer, mask, pos)
				var kind = 7 if layer == 4 else (6 if layer == 3 else (10 if layer == 2 else (9 if layer == 1 else 11)))
				ground_builder.quad(Rect2(x * 8, y * 8, 8, 8), texture_region, Vector4(0, 0, 0, kind))
		if layer == WorldTypes.Layer.PATH and _bridge_halo:
			_build_bridges(ground_builder, origin)
	if not build_foliage:
		_build_fallback_wall_shadows(ground_builder, origin)
	_build_plants(plant_builder, origin)
	ground = ground_builder.finish()
	plants = plant_builder.finish()
	if build_foliage:
		ground_3d = FoliageChunkBuilder.ground_arrays(ground)
		plants_3d = FoliageChunkBuilder.plant_arrays(plants, coords, visuals.texture_size)
		reflections_3d = FoliageChunkBuilder.reflection_arrays(ground)
		foliage = FoliageChunkBuilder.build(cells, coords, visuals, snapshot.world_seed, water.profiles)
	snapshot = null

func _flatten_layer(origin: Vector2i, layer: int) -> PackedInt32Array:
	var values = PackedInt32Array()
	values.resize(STRIDE * STRIDE)
	values.fill(WorldTypes.Tile.WATER if layer == WorldTypes.Layer.TERRAIN else -1)
	var area = Rect2i(origin - Vector2i.ONE, Vector2i.ONE * STRIDE)
	# Read the worker-owned buffers by chunk. Ocean chunks and empty object layers
	# need no per-cell WorldData lookup; overlays retain their sparse storage.
	for coords in snapshot.chunks:
		var chunk: WorldChunkData = snapshot.chunks[coords]
		var base: Vector2i = coords * SIZE
		var overlap = Rect2i(base, Vector2i.ONE * SIZE).intersection(area)
		if not overlap.has_area():
			continue
		if layer == WorldTypes.Layer.TERRAIN:
			for y in range(overlap.position.y, overlap.end.y):
				for x in range(overlap.position.x, overlap.end.x):
					values[(y - origin.y + 1) * STRIDE + x - origin.x + 1] = chunk.terrain[(y - base.y) * SIZE + x - base.x]
		else:
			for local in chunk.objects:
				if local.z != layer:
					continue
				var point = base + Vector2i(local.x, local.y)
				if overlap.has_point(point):
					var tile = chunk.objects[local]
					values[(point.y - origin.y + 1) * STRIDE + point.x - origin.x + 1] = tile
					if layer == WorldTypes.Layer.PATH and visuals.is_bridge(tile):
						_bridge_halo = true
	# Outside-world cells are void, including the partially filled edge chunks.
	if snapshot.is_ocean() or Rect2i(0, 0, snapshot.map_size, snapshot.map_size).encloses(area):
		return values
	for y in range(STRIDE):
		for x in range(STRIDE):
			if not snapshot.contains(origin + Vector2i(x - 1, y - 1)):
				values[y * STRIDE + x] = -1
	return values

func _build_fallback_wall_shadows(builder: MeshBuilder, origin: Vector2i) -> void:
	# The spatial renderer casts real shadows. Flat atlas shadows belong only to
	# the 2D fallback, never to spatial meshes that would discard them on the GPU.
	var walls := cells[WorldTypes.Layer.WALL]
	for y in range(SIZE):
		for x in range(SIZE):
			var pos := origin + Vector2i(x, y)
			var index := (y + 1) * STRIDE + x + 1
			if not snapshot.contains(pos) or walls[index] >= 0:
				continue
			var mask := int(walls[index - 1] >= 0) | (int(walls[index - STRIDE] >= 0) << 1) | (int(walls[index - STRIDE - 1] >= 0) << 2)
			var source: int = FALLBACK_WALL_SHADOWS[mask]
			if source >= 0:
				builder.quad(Rect2(x * 8, y * 8, 8, 8), visuals.region(5, source, 0, pos), Vector4(0, 0, 0, 8))

func _build_plants(builder: MeshBuilder, origin: Vector2i) -> void:
	# Animated crowns and tall sprites can overhang their owning cell. Every
	# chunk draws its clipped share from the same immutable neighboring snapshot.
	# This keeps seams independent of cache installation / node drawing order.
	var bounds = Rect2(Vector2.ZERO, Vector2(snapshot.chunk_rect(coords).size * WorldTypes.CELL_SIZE))
	for y in range(SIZE + visuals.foliage_halo.y):
		for x in range(-visuals.foliage_halo.x, SIZE + 1):
			var pos = origin + Vector2i(x, y)
			if not snapshot.contains(pos):
				continue
			var tile = snapshot.get_cell(pos.x, pos.y, WorldTypes.Layer.PLANT)
			if not visuals.plant_regions.has(tile):
				continue
			if build_foliage and visuals.spatial_bush(tile):
				if x >= 0 and x < SIZE and y < SIZE:
					plant_count += 1
				continue # The spatial pass renders this shrub and receives shadows.
			var source: Rect2 = visuals.plant_regions[tile]
			if visuals.is_farm_row(tile):
				var mask = int(visuals.is_farm_row(snapshot.get_cell(pos.x - 1, pos.y, WorldTypes.Layer.FLOOR))) * 8
				mask |= int(visuals.is_farm_row(snapshot.get_cell(pos.x + 1, pos.y, WorldTypes.Layer.FLOOR))) * 32
				source = visuals.tile_region(tile, WorldTypes.Layer.PLANT, mask, pos)
			var animation = visuals.animation_region(source)
			var region: Rect2 = animation.region
			var rect = Rect2(x * 8 - animation.padding, y * 8 + 8 - region.size.y, region.size.x, region.size.y)
			var clipped = rect.intersection(bounds)
			if clipped.has_area():
				var global_origin = (rect.position + Vector2(FoliageChunkBuilder.animation_origin(coords))).posmod(65536.0)
				var step_y = region.size.y / visuals.texture_size.y if animation.kind != EnvironmentAnimationAtlas.Kind.STILL else 0.0
				builder.quad(clipped, Rect2(region.position + clipped.position - rect.position, clipped.size), Vector4(global_origin.x, global_origin.y, step_y, animation.kind), region)
			if x >= 0 and x < SIZE and y < SIZE:
				plant_count += 1

func _build_bridges(builder: MeshBuilder, origin: Vector2i) -> void:
	# Horizontal bridge art has a one-cell support overhang. Clip it
	# to each chunk and include the neighboring half, so draw order cannot hide
	# the support at a chunk seam. Gameplay still occupies one row or column.
	var bounds = Rect2(Vector2.ZERO, Vector2(snapshot.chunk_rect(coords).size * WorldTypes.CELL_SIZE))
	for y in range(-1, SIZE):
		for x in range(-1, SIZE):
			var pos = origin + Vector2i(x, y)
			var tile = cells[WorldTypes.Layer.PATH][(y + 1) * STRIDE + x + 1]
			if not visuals.is_bridge(tile):
				continue
			var mask = 0
			var bit = 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if visuals.tiles_connect(tile, snapshot.get_cell(pos.x + dx, pos.y + dy, WorldTypes.Layer.PATH)):
						mask |= 1 << bit
					bit += 1
			var region = visuals.tile_region(tile, WorldTypes.Layer.PATH, mask, pos)
			var rect = Rect2(Vector2(x, y) * WorldTypes.CELL_SIZE, region.size)
			var clipped = rect.intersection(bounds)
			if clipped.has_area():
				builder.quad(clipped, Rect2(region.position + clipped.position - rect.position, clipped.size), Vector4(0, 0, 0, 12))

func _build_terrain(builder: MeshBuilder, origin: Vector2i) -> void:
	# Display tiles sit between simulation cell centers. Clip to this chunk's
	# exact bounds so terrain cannot paint over a neighbor chunk's structures.
	# The shared halo and world coordinate variant seed make clipped halves agree.
	var size = snapshot.chunk_rect(coords).size * WorldTypes.CELL_SIZE
	var bounds = Rect2(Vector2.ZERO, Vector2(size))
	for y in range(-1, SIZE):
		for x in range(-1, SIZE):
			var rect = Rect2(x * 8 + 4, y * 8 + 4, 8, 8)
			var clipped = rect.intersection(bounds)
			if not clipped.has_area():
				continue
			var index = (y + 1) * STRIDE + x + 1
			var corners = int(visuals.terrain_is_land(cells[0][index]))
			corners |= int(visuals.terrain_is_land(cells[0][index + 1])) << 1
			corners |= int(visuals.terrain_is_land(cells[0][index + STRIDE])) << 2
			corners |= int(visuals.terrain_is_land(cells[0][index + STRIDE + 1])) << 3
			var profile = int(water.profiles[index]) | (int(water.profiles[index + 1]) << 1)
			profile |= (int(water.profiles[index + STRIDE]) << 2) | (int(water.profiles[index + STRIDE + 1]) << 3)
			var key = visuals.terrain_key(cells[0][index], cells[0][index + 1], cells[0][index + STRIDE], cells[0][index + STRIDE + 1], profile)
			var animation = visuals.animation_region(visuals.material_region(key, origin + Vector2i(x, y)))
			var region: Rect2 = animation.region
			var texture_rect = Rect2(region.position + clipped.position - rect.position, clipped.size)
			var kind = EnvironmentAnimationAtlas.Kind.WATER if corners == 0 else (EnvironmentAnimationAtlas.Kind.GRASS if corners == 15 else EnvironmentAnimationAtlas.Kind.SHORE)
			var step_y = region.size.y / visuals.texture_size.y if animation.kind != EnvironmentAnimationAtlas.Kind.STILL else 0.0
			if step_y > 0.0:
				# A transparent road / bed backing still reveals the terrain below.
				# Keep those covered grass poses at rest so soil caps and structure
				# shadows cannot flicker as blades bend beneath an authored overlay.
				for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.WALL + 1):
					if cells[layer][index] >= 0 or cells[layer][index + 1] >= 0 or cells[layer][index + STRIDE] >= 0 or cells[layer][index + STRIDE + 1] >= 0:
						step_y = 0.0
						break
			var global_origin = (rect.position + Vector2(FoliageChunkBuilder.animation_origin(coords))).posmod(65536.0)
			builder.quad(clipped, texture_rect, Vector4(global_origin.x, global_origin.y, step_y, kind), region)

class MeshBuilder:
	extends RefCounted
	var vertices = PackedVector2Array()
	var uvs = PackedVector2Array()
	var atlas_bounds = PackedFloat32Array()
	var motion = PackedFloat32Array()
	var indices = PackedInt32Array()
	var texture_size: Vector2
	func _init(size: Vector2) -> void:
		texture_size = size
	func quad(rect: Rect2, texture_rect: Rect2, animation: Vector4 = Vector4.ZERO, full_region: Rect2 = Rect2()) -> void:
		var index = vertices.size()
		vertices.append_array(PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]))
		var uv = Rect2(texture_rect.position / texture_size, texture_rect.size / texture_size)
		var region = full_region if full_region.has_area() else texture_rect
		var clamp_uv = Rect2(region.position / texture_size, region.size / texture_size)
		uvs.append_array(PackedVector2Array([uv.position, Vector2(uv.end.x, uv.position.y), uv.end, Vector2(uv.position.x, uv.end.y)]))
		for _vertex in range(4):
			atlas_bounds.append_array(PackedFloat32Array([clamp_uv.position.x, clamp_uv.position.y, clamp_uv.end.x, clamp_uv.end.y]))
			motion.append_array(PackedFloat32Array([animation.x, animation.y, animation.z, animation.w]))
		indices.append_array(PackedInt32Array([index, index + 1, index + 2, index, index + 2, index + 3]))
	func finish() -> Array:
		if vertices.is_empty():
			return []
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_CUSTOM0] = atlas_bounds
		arrays[Mesh.ARRAY_CUSTOM1] = motion
		arrays[Mesh.ARRAY_INDEX] = indices
		return arrays
