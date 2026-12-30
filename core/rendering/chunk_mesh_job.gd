class_name ChunkMeshJob
extends RefCounted

const SettlementAtlas = preload("res://core/rendering/settlement_atlas.gd")
const SettlementDetails = preload("res://core/rendering/settlement_details.gd")
const SIZE = WorldTypes.CHUNK_SIZE
const STRIDE = SIZE + 2
const FENCE_SIDES = [[Vector2i.UP, 2], [Vector2i.LEFT, 8], [Vector2i.RIGHT, 32], [Vector2i.DOWN, 128]]

# Godot 4.8 can race while specializing a dynamic operator on first use.
# Keep each pass single-writer while allowing adjacent chunks to run
# different passes in parallel. The renderer never waits on these locks.
static var _tile_stage := Mutex.new()
static var _growth_stage := Mutex.new()
static var _field_stage := Mutex.new()
static var _object_stage := Mutex.new()

var coords: Vector2i
var epoch: int
var version: int
var task_id: int = -1
var snapshot: WorldData
var visuals: TileVisuals
var ground: Array = []
var plants: Array = []
var reflections: Array = []
var foliage: Dictionary = {}
var contact: PackedByteArray
var water: WaterSurfaceBuilder.Fields
var water_bounds = Rect2()
var island_ground: Dictionary = {}
var plant_count: int = 0
var payload_bytes: int = 0
var cells: Array[PackedInt32Array] = []
var _bridge_halo: bool = false
# Construct native objects on the scheduling thread. Each job owns its CPU
# buffers; workers only fill them and never create scene or GPU resources.
var _kernel = RenderKernel.new()
var _ground_builder = ChunkMeshBuffer.new()
var _plant_builder = ChunkMeshBuffer.new()
var _cancel_mutex = Mutex.new()
var _cancelled = false

func cancel() -> void:
	_cancel_mutex.lock()
	_cancelled = true
	_cancel_mutex.unlock()

func is_cancelled() -> bool:
	_cancel_mutex.lock()
	var value = _cancelled
	_cancel_mutex.unlock()
	return value

func _abort() -> bool:
	if not is_cancelled():
		return false
	snapshot = null
	return true

func build() -> void:
	if _abort(): return
	var origin := coords * SIZE
	_tile_stage.lock()
	var settlement := SettlementDetails.new(snapshot, coords)
	var grass_masks := _build_tiles(origin, settlement)
	_tile_stage.unlock()
	if _abort(): return

	_growth_stage.lock()
	var habitat := IslandGround.new(snapshot, coords, visuals.mesh_objects.leaf_litter_level)
	habitat.beds = settlement.furrows
	habitat.place_aprons(settlement.furniture)
	var details := WoodlandDetails.build(snapshot, coords, visuals, habitat)
	details = settlement.include_fixtures(details, habitat if visuals.mesh_objects.details_enabled and visuals.mesh_objects.island_details_enabled else null)
	_growth_stage.unlock()
	if _abort(): return

	_field_stage.lock()
	var layout := MeshObjectBuilder.Layout.new(visuals, snapshot, coords, snapshot.world_seed)
	habitat.place_scuffs(details, layout)
	var roofs := WeatherShelter.footprints(snapshot, coords, visuals)
	settlement.locate_windows(habitat)
	island_ground = habitat.texture_field(visuals.ground_transitions, roofs.is_empty() and settlement.windows.is_empty())
	WeatherShelter.stamp(island_ground, roofs)
	settlement.stamp_lights(island_ground, habitat)
	WeatherShelter.falling_weather(island_ground)
	var crown_neighbours := visuals.mesh_objects.canopy_neighbours.build(snapshot, coords, visuals, details, layout)
	_field_stage.unlock()
	if _abort(): return

	_object_stage.lock()
	foliage = FoliageChunkBuilder.build(cells, coords, visuals, snapshot.world_seed, water.profiles,
		crown_neighbours, details, _foliage_shore(habitat._springs), snapshot.climate_enabled,
		snapshot.climate_offset, snapshot, layout, grass_masks, settlement.windows)
	if not is_cancelled():
		settlement.append_shadows(foliage, visuals, origin)
		foliage.receiver = LightloomReceiverCache.prepare_chunk(foliage.meshes, foliage.mesh_reflections, visuals.mesh_objects.batches)
		contact = ContactOcclusion.build(snapshot, coords, visuals, details, layout, settlement.interiors)
		_prepare_upload()
	_object_stage.unlock()
	snapshot = null

func _build_tiles(origin: Vector2i, settlement: SettlementDetails) -> Array:
	# Flatten immutable chunk snapshots including a one-cell neighbor halo.
	for layer in range(WorldTypes.LAYER_COUNT):
		cells.append(_flatten_layer(origin, layer))
	if is_cancelled(): return []
	water_bounds = _reflection_coverage()
	water = WaterSurfaceBuilder.build(snapshot, coords, _kernel)
	var ground_builder = _ground_builder
	ground_builder.configure(visuals.texture_size)
	var plant_builder = _plant_builder
	plant_builder.configure(visuals.texture_size)
	settlement.stamp_outlets(snapshot, origin, water.surface)
	var grass_masks := _build_terrain(ground_builder, origin)
	if is_cancelled(): return []
	for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT):
		if not cells[layer].has(WorldTypes.Tile.BRIDGE) and cells[layer].count(-1) == cells[layer].size():
			continue
		if layer == WorldTypes.Layer.FENCE:
			_build_fences(ground_builder, origin)
			continue
		if layer == WorldTypes.Layer.FLOOR:
			_build_floors(ground_builder, origin, settlement.interiors)
		for y in range(SIZE):
			for x in range(SIZE):
				var pos = origin + Vector2i(x, y)
				if not snapshot.contains(pos):
					continue
				var index = (y + 1) * STRIDE + x + 1
				var mask = 0
				var lining = 0
				var tile = cells[layer][index]
				if not visuals.has_tile(tile) or visuals.is_bridge(tile) or not visuals.mesh_preset(tile).is_empty():
					continue
				# The full-width field soil comes from the same material
				# pass as the market gardens, including its outer banks.
				if layer == WorldTypes.Layer.FLOOR and (visuals.floor_overlays.has_tile(tile) or settlement.furrows.has(pos)):
					continue
				if visuals.tile_connects(tile):
					var bit = 0
					for dy in range(-1, 2):
						for dx in range(-1, 2):
							var neighbor = index + dy * STRIDE + dx
							if visuals.tiles_connect(tile, cells[layer][neighbor]):
								mask |= 1 << bit
							elif layer == WorldTypes.Layer.WALL and visuals.floor_overlays.has_tile(cells[WorldTypes.Layer.FLOOR][neighbor]):
								var step = Vector2i(dx, dy)
								if settlement.joins_wall(pos + step, step):
									mask |= 1 << bit
								else:
									lining |= 1 << bit
							elif layer == WorldTypes.Layer.PATH and absi(dx) + absi(dy) == 1 and visuals.floor_overlays.has_tile(cells[WorldTypes.Layer.FLOOR][neighbor]):
								# A road that meets a paved entrance reaches the shared edge.
								mask |= 1 << bit
							bit += 1
				var texture_region = visuals.tile_region(tile, layer, mask, pos)
				var kind = 7 if layer == 4 else (6 if layer == 3 else (10 if layer == 2 else (9 if layer == 1 else 11)))
				var finish = _finish_at(pos) if layer == WorldTypes.Layer.WALL else 0
				var paint = Vector4(mask if layer == WorldTypes.Layer.WALL else 0, lining, finish, kind)
				if layer == WorldTypes.Layer.PATH and tile in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD] and _finish_at(pos):
					var lane = SettlementAtlas.lane_tile(mask, pos)
					var axes = SettlementAtlas.street_axes(snapshot, pos, mask)
					var style = 1 if tile == WorldTypes.Tile.DIRT_ROAD else 2
					var corners = SettlementAtlas.paved_corners(mask)
					paint = Vector4(lane.x, lane.y, style + axes * 2 + corners * 8, kind)
				ground_builder.quad(Rect2(x * 8, y * 8, 8, 8), texture_region, paint)
		if layer == WorldTypes.Layer.PATH and _bridge_halo:
			_build_bridges(ground_builder, origin)
	if is_cancelled(): return []
	_build_plants(plant_builder, origin)
	var ground_source = ground_builder.finish()
	var plant_source = plant_builder.finish()
	if is_cancelled(): return []
	ground = FoliageChunkBuilder.ground_arrays(ground_source, _kernel)
	plants = FoliageChunkBuilder.plant_arrays(plant_source, _kernel)
	reflections = FoliageChunkBuilder.reflection_arrays(ground_source, _kernel)
	if is_cancelled(): return []
	return grass_masks

# Charge the packed buffers on the worker. A sparse chunk can use just a
# handful of catalogue parts. Reuse the same list for its GPU upload.
func _prepare_upload() -> void:
	var meshes: Array[PackedFloat32Array] = foliage.meshes
	var reflected: Array[PackedFloat32Array] = foliage.mesh_reflections
	var slots = PackedInt32Array()
	var floats = 0
	for i in meshes.size():
		if meshes[i].is_empty(): continue
		slots.append(i)
		floats += meshes[i].size() + reflected[i].size()
	foliage.mesh_slots = slots
	payload_bytes = floats * 4 + _payload_bytes([
		ground, plants, reflections, cells, contact, island_ground,
		water.surface, water.coast, water.seabed, foliage.grass,
		foliage.casters, foliage.sprite_casters, foliage.bushes, foliage.bush_solids,
		foliage.prop_batches, foliage.receiver.get("groups", {}),
		foliage.canopy_neighbours.get("values", PackedByteArray())])

static func _payload_bytes(value: Variant) -> int:
	match typeof(value):
		TYPE_PACKED_BYTE_ARRAY: return value.size()
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY: return value.size()*4
		TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_VECTOR2_ARRAY: return value.size()*8
		TYPE_PACKED_VECTOR3_ARRAY: return value.size()*12
		TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY: return value.size()*16
		TYPE_ARRAY, TYPE_DICTIONARY:
			var count = 0
			for item in (value.values() if value is Dictionary else value): count += _payload_bytes(item)
			return count
	return 0

# A spring can be smaller than one water tile. Include its native footprint
# in the mirror and grass clearance, never in the terrain or depth texture.
func _foliage_shore(springs: Array[Dictionary]) -> PackedByteArray:
	if springs.is_empty(): return water.surface
	var shore := water.surface.duplicate()
	const CELL = WorldTypes.CELL_SIZE
	const REACH = WaterSurfaceBuilder.REACH * CELL
	for spring in springs:
		var pixels: Rect2i = spring.bounds
		var pool := Rect2(Vector2(pixels.position) / WorldTypes.PIXELS_PER_UNIT, Vector2(pixels.size) / WorldTypes.PIXELS_PER_UNIT)
		var visible := pool.intersection(Rect2(0, 0, SIZE * CELL, SIZE * CELL))
		if visible.has_area():
			water_bounds = water_bounds.merge(visible) if water_bounds.has_area() else visible
		# Nearby roots can reflect across a chunk boundary. Keep the closest
		# conservative distance in the same signed channel as the coastline.
		for y in range(SIZE):
			for x in range(SIZE):
				var p := (Vector2(x, y) + Vector2(0.5, 0.5)) * CELL
				var distance := p.distance_to(p.clamp(pool.position, pool.end))
				var at := ((y + 1) * STRIDE + x + 1) * 4 + 1
				shore[at] = maxi(shore[at], ceili(127.5 * (1.0 - distance / REACH)))
	return shore

func _reflection_coverage() -> Rect2:
	var terrain = cells[WorldTypes.Layer.TERRAIN]
	if not terrain.has(WorldTypes.Tile.WATER): return Rect2()
	var bounds = Rect2i()
	for y in range(STRIDE):
		for x in range(STRIDE):
			if terrain[y * STRIDE + x] != WorldTypes.Tile.WATER: continue
			var cell = Vector2i(x - 1, y - 1)
			if bounds.has_area():
				bounds = bounds.expand(cell).expand(cell + Vector2i.ONE)
			else:
				bounds = Rect2i(cell, Vector2i.ONE)
	# Halo water and the animated wash can both reach an adjacent shore tile.
	return Rect2(bounds.position * WorldTypes.CELL_SIZE, bounds.size * WorldTypes.CELL_SIZE).grow(2 * WorldTypes.CELL_SIZE)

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

func _build_plants(builder: ChunkMeshBuffer, origin: Vector2i) -> void:
	# Crowns and tall sprites can overhang their owning cell. Every
	# chunk draws its clipped share from the same immutable neighboring snapshot.
	# This keeps seams independent of cache installation / node drawing order.
	var bounds = Rect2(Vector2.ZERO, Vector2(snapshot.chunk_rect(coords).size * WorldTypes.CELL_SIZE))
	var sites: Array[Vector3i] = []
	var area = Rect2i(origin-Vector2i(visuals.foliage_halo.x,0),
		Vector2i(SIZE+visuals.foliage_halo.x*2,SIZE+visuals.foliage_halo.y))
	for owner: Vector2i in snapshot.chunks:
		var chunk: WorldChunkData = snapshot.chunks[owner]
		var base = owner*SIZE
		for entry: Vector3i in chunk.objects:
			if entry.z != WorldTypes.Layer.PLANT: continue
			var pos = base+Vector2i(entry.x,entry.y)
			if not area.has_point(pos) or not snapshot.contains(pos): continue
			var local = pos-origin
			sites.append(Vector3i(local.x,local.y,chunk.objects[entry]))
	# Match the old row scan, including root counts and clipped overhang order.
	sites.sort_custom(func(a: Vector3i,b: Vector3i): return a.y < b.y or (a.y == b.y and a.x < b.x))
	for site in sites:
		var x = site.x
		var y = site.y
		var pos = origin+Vector2i(x,y)
		var tile = site.z
		if not visuals.mesh_preset(tile).is_empty():
			if x >= 0 and x < SIZE and y < SIZE:
				plant_count += 1
			continue # Complete mesh parts belong to their root chunk.
		if not visuals.plant_regions.has(tile):
			continue
		if visuals.spatial_bush(tile):
			if x >= 0 and x < SIZE and y < SIZE:
				plant_count += 1
			continue # The spatial pass renders this shrub and receives shadows.
		var source: Rect2 = visuals.plant_regions[tile]
		if visuals.is_farm_row(tile):
			var mask = int(visuals.is_farm_row(snapshot.get_cell(pos.x - 1, pos.y, WorldTypes.Layer.FLOOR))) * 8
			mask |= int(visuals.is_farm_row(snapshot.get_cell(pos.x + 1, pos.y, WorldTypes.Layer.FLOOR))) * 32
			source = visuals.tile_region(tile, WorldTypes.Layer.PLANT, mask, pos)
		var animation = visuals.animation_region(source, pos)
		var region: Rect2 = animation.region
		var size = region.size / WorldTypes.PIXELS_PER_UNIT
		var rect = Rect2(Vector2(x * 8 - animation.padding / WorldTypes.PIXELS_PER_UNIT, y * 8 + 8 - size.y), size)
		var clipped = rect.intersection(bounds)
		if clipped.has_area():
			# Both halves of a clipped plant stand on its original foot.
			var atlas = Rect2(region.position + (clipped.position - rect.position) * WorldTypes.PIXELS_PER_UNIT, clipped.size * WorldTypes.PIXELS_PER_UNIT)
			builder.quad(clipped, atlas, Vector4(0, rect.end.y, 0, 0), region)
		if x >= 0 and x < SIZE and y < SIZE:
			plant_count += 1

func _build_bridges(builder: ChunkMeshBuffer, origin: Vector2i) -> void:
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
			var rect = Rect2(Vector2(x, y) * WorldTypes.CELL_SIZE, region.size / WorldTypes.PIXELS_PER_UNIT)
			var clipped = rect.intersection(bounds)
			if clipped.has_area():
				var height := visuals.shadow_profile(tile).bounds(0).end.y
				var source := Rect2(region.position + (clipped.position - rect.position) * WorldTypes.PIXELS_PER_UNIT, clipped.size * WorldTypes.PIXELS_PER_UNIT)
				# Across the planks. An overhang clipped into the next
				# chunk contains posts only, with no surface to collect snow.
				var across := Vector2.DOWN if region.size.y > region.size.x else Vector2.RIGHT
				if clipped.position.y > rect.position.y:
					across = Vector2.ZERO
				builder.quad(clipped, source, Vector4(across.x, across.y, height, 12))

func _build_terrain(builder: ChunkMeshBuffer, origin: Vector2i) -> Array:
	# Batch the original four-corner stencil, clipped halves and atlas phase.
	# Workers consume immutable lookups; authored terrain pixels stay intact.
	var has_grass = Array(visuals.grass_tiles).any(func(tile): return cells[0].has(tile))
	return builder.terrain(cells[0],water.profiles,visuals._terrain_materials,visuals._terrain_land,
		visuals._terrain_blend_lookup,origin,snapshot.chunk_rect(coords).size*WorldTypes.CELL_SIZE,
		FoliageChunkBuilder.animation_origin(coords),visuals._grass_masks if has_grass else {},visuals._uniform_terrain)

# Static masonry reuses the unused sprite animation channels. Neighbor
# quarters inherit the donor's finish even across a chunk boundary.
func _finish_at(pos: Vector2i) -> int:
	var owner = WorldData.chunk_at(pos)
	var chunk: WorldChunkData = snapshot.chunks.get(owner)
	if not chunk or chunk.settlement.is_empty(): return 0
	var local = pos - owner * SIZE
	return chunk.settlement[local.y * SIZE + local.x]

static func _sides(layer: PackedInt32Array, index: int) -> int:
	return int(layer[index - STRIDE] >= 0) * 2 + int(layer[index - 1] >= 0) * 8 \
		+ int(layer[index + 1] >= 0) * 32 + int(layer[index + STRIDE] >= 0) * 128

# A removed wall or flagstone keeps its finish in the site footprint.
# Wear only those edges. A deliberate street opening keeps its clean sill.
const BROKEN_SIDES = [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]
const OFFSETS = [-STRIDE, -1, 1, STRIDE]
func _floor_wear(tile: int, pos: Vector2i, index: int, occupied: PackedByteArray) -> int:
	var edges = 0
	for side in 4:
		var next: int = index + OFFSETS[side]
		if occupied[next] or cells[WorldTypes.Layer.PATH][next] >= 0 or cells[WorldTypes.Layer.FENCE][next] >= 0: continue
		if _finish_at(pos + BROKEN_SIDES[side]): edges |= 1 << side
	var crack = int(tile == WorldTypes.Tile.CRACKED_FLOOR) + 2 * int(tile == WorldTypes.Tile.CRACKED_FLOOR2)
	if not (edges or crack): return 0
	# Orient the edge lookup with the cell. The underlying paving and
	# its silhouette never turn, even for a quarter in a different chunk.
	var phase = WorldTypes.coordinate_hash(pos.x, pos.y, snapshot.world_seed + 617) & 7
	if phase & 1: edges = (edges & 9) | (edges & 2) << 1 | (edges & 4) >> 1
	if phase & 2: edges = (edges & 6) | (edges & 1) << 3 | (edges & 8) >> 3
	if phase & 4: edges = (edges & 5) << 1 | (edges & 10) >> 1
	return (edges << 8) | (crack << 12) | (phase << 14)

func _build_floors(builder: ChunkMeshBuffer, origin: Vector2i, interiors: Dictionary = {}) -> void:
	var floors = cells[WorldTypes.Layer.FLOOR]
	var walls = cells[WorldTypes.Layer.WALL]
	var occupied = PackedByteArray()
	occupied.resize(STRIDE * STRIDE)
	for index in range(occupied.size()):
		# Paving meets standing masonry without an artificial grass seam. Wall
		# cells supply support to the stencil, but never donate floor artwork.
		occupied[index] = int(visuals.floor_overlays.has_tile(floors[index]) or walls[index] >= 0)
	for y in range(SIZE):
		for x in range(SIZE):
			var pos = origin + Vector2i(x, y)
			if not snapshot.contains(pos): continue
			var index = (y + 1) * STRIDE + x + 1
			var tile = floors[index]
			var own_floor = visuals.floor_overlays.has_tile(tile)
			if tile >= 0 and not own_floor: continue # Cultivated soil keeps its authored row ends.
			if not own_floor and (walls[index] >= 0 or not visuals.terrain_is_land(cells[0][index])): continue
			var masks = PackedByteArray()
			var junctions: Array[Vector2i] = []
			for quarter in range(4):
				var junction = Vector2i(x - 1 + quarter % 2, y - 1 + quarter / 2)
				junctions.append(junction)
				var start = (junction.y + 1) * STRIDE + junction.x + 1
				masks.append(occupied[start] | (occupied[start + 1] << 1)
					| (occupied[start + STRIDE] << 2) | (occupied[start + STRIDE + 1] << 3))
			var paint = Vector4(0, 0, 0, 10)
			if own_floor:
				paint.z = _finish_at(pos)
				if paint.z:
					if tile != WorldTypes.Tile.CLEAN_FLOOR or masks.count(15) != 4:
						paint.z += _floor_wear(tile, pos, index, occupied)
					paint.x = _sides(walls, index)
					paint.y = 256 + interiors[pos] if interiors.has(pos) else _sides(cells[WorldTypes.Layer.PATH], index)
			if own_floor and masks.count(15) == 4:
				builder.quad(Rect2(x * 8, y * 8, 8, 8), visuals.tile_region(tile, WorldTypes.Layer.FLOOR, 0, pos), paint)
				continue
			for quarter in range(4):
				if masks[quarter] == 0: continue
				var junction = junctions[quarter]
				var donor = tile if own_floor else -1
				if donor < 0:
					var nearest = 3
					var owner = 3 - quarter
					var paving = 0
					for bit in range(4):
						var sample = (junction.y + 1 + bit / 2) * STRIDE + junction.x + 1 + bit % 2
						var distance = absi(bit % 2 - owner % 2) + absi(bit / 2 - owner / 2)
						if visuals.floor_overlays.has_tile(floors[sample]):
							paving |= 1 << bit
							if distance < nearest:
								nearest = distance
								donor = floors[sample]
								paint.z = _finish_at(origin + junction + Vector2i(bit % 2, bit / 2))
					# Only close a concave corner surrounded by three real floor
					# cells. Virtual wall coverage keeps paving flush inside rooms;
					# it must never grow paving into grass outside a wall corner.
					if paving != (15 ^ (1 << owner)): continue
				if donor < 0: continue
				var region = visuals.floor_quarter(donor, masks[quarter], quarter, origin + junction)
				if region.has_area():
					var half = WorldTypes.CELL_SIZE / 2
					var offset = Vector2i(quarter % 2, quarter / 2) * half
					var origin_px = Vector2i(x, y) * WorldTypes.CELL_SIZE + offset
					builder.quad(Rect2(origin_px, Vector2i.ONE * half), region, paint)

func _build_fences(builder: ChunkMeshBuffer, origin: Vector2i) -> void:
	# Each full native fence drawing fits one cell. Its root is shared by the
	# upright depth plane and mirrored card, including at the chunk boundary.
	for y in range(SIZE):
		for x in range(SIZE):
			var pos = origin + Vector2i(x, y)
			var tile = cells[WorldTypes.Layer.FENCE][(y + 1) * STRIDE + x + 1]
			if not visuals.has_tile(tile):
				continue
			var mask = 16
			for side in FENCE_SIDES:
				var neighbor: Vector2i = pos + side[0]
				if visuals.tiles_connect(tile, snapshot.get_cell(neighbor.x, neighbor.y, WorldTypes.Layer.FENCE)):
					mask |= side[1]
			var region = visuals.tile_region(tile, WorldTypes.Layer.FENCE, mask, pos)
			var rect = Rect2(Vector2i(x, y) * WorldTypes.CELL_SIZE, Vector2i.ONE * WorldTypes.CELL_SIZE)
			builder.quad(rect, region, Vector4(0, rect.end.y, 0, 6), region)
