class_name ContactOcclusion
extends RefCounted

# World-space ambient occlusion from closed solids. Near-ground contact keeps
# native resolution; broad canopy shade uses quarter-native samples in the same
# R8 atlas. Workers stamp frozen templates without screen depth or light state.
const REACH = 3.0
const MARGIN = 1
const PIXELS = WorldTypes.CHUNK_SIZE * WorldTypes.CELL_SIZE
const FIELD_SIZE = PIXELS + MARGIN * 2
const CANOPY_STRIDE = 4
const CANOPY_SIZE = PIXELS / CANOPY_STRIDE + MARGIN * 2
const FIELD_HEIGHT = FIELD_SIZE + CANOPY_SIZE

static func compile(solids: Array) -> Dictionary:
	var boxes: Array[AABB] = []
	var area = Rect2()
	for solid: AABB in solids:
		if solid.position.y >= REACH or solid.end.y <= 0.0:
			continue
		boxes.append(solid)
		var extent = Rect2(Vector2(solid.position.x, solid.position.z / FoliageChunkBuilder.GROUND_SCALE),
			Vector2(solid.size.x, solid.size.z / FoliageChunkBuilder.GROUND_SCALE)).grow(REACH)
		area = area.merge(extent) if area.has_area() else extent
	var rect = Rect2i(area.position.floor(), area.end.ceil() - area.position.floor())
	var values = PackedByteArray()
	values.resize(rect.size.x * rect.size.y)
	for y in range(rect.size.y):
		for x in range(rect.size.x):
			var point = Vector2(rect.position + Vector2i(x, y)) + Vector2.ONE * 0.5
			point.y *= FoliageChunkBuilder.GROUND_SCALE
			var occlusion = 0.0
			for box in boxes:
				var distance = Vector2(maxf(maxf(box.position.x - point.x, point.x - box.end.x), 0.0),
					maxf(maxf(box.position.z - point.y, point.y - box.end.z), 0.0)).length()
				var range_weight = maxf(0.0, 1.0 - distance / REACH)
				var height_weight = box.end.y / (box.end.y + distance + 1.0)
				var grounding = 1.0 - maxf(0.0, box.position.y) / REACH
				occlusion = maxf(occlusion, range_weight * range_weight * height_weight * grounding)
			values[y * rect.size.x + x] = roundi(occlusion * 255.0)
	var template = {"rect": rect, "values": values}
	template.make_read_only()
	return template

static func build(snapshot: WorldData, coords: Vector2i, visuals: TileVisuals, details: Array[Dictionary] = [], layout: MeshObjectBuilder.Layout = null, interiors: Dictionary = {}) -> PackedByteArray:
	if layout == null: layout = MeshObjectBuilder.Layout.new(visuals, snapshot, coords, snapshot.world_seed)
	var poses: Array[Transform3D] = []
	var contacts: Array[Dictionary] = []
	var shade: Array[Dictionary] = []
	var origin = coords * WorldTypes.CHUNK_SIZE
	# Read sparse object entries, never scan every empty cell/layer of ocean.
	# The bounded neighbour snapshot supplies contact across owner chunk seams.
	var halo = maxi(2, maxi(visuals.foliage_halo.x, visuals.foliage_halo.y))
	var area = Rect2i(origin - Vector2i.ONE * halo, Vector2i.ONE * (WorldTypes.CHUNK_SIZE + halo * 2))
	for owner: Vector2i in snapshot.chunks:
		var chunk: WorldChunkData = snapshot.chunks[owner]
		var base = owner * WorldTypes.CHUNK_SIZE
		if not Rect2i(base, Vector2i.ONE * WorldTypes.CHUNK_SIZE).intersects(area):
			continue
		for entry: Vector3i in chunk.objects:
			var cell = base + Vector2i(entry.x, entry.y)
			if not area.has_point(cell):
				continue
			var tile: int = chunk.objects[entry]
			var placement = layout.plant(cell, entry.z, tile)
			if not placement.is_empty():
				var variant: Dictionary = placement.variant
				var transform: Transform3D = placement.transform
				poses.append(transform)
				contacts.append(variant.contact)
				shade.append(variant.ambient)
				continue
			if not visuals.has_tile(tile) or visuals.spatial_bush(tile):
				continue
			var profile = visuals.shadow_profile(tile)
			if not profile.casts_shadow():
				continue
			var mask = 0
			if profile.connected:
				var bit = 0
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						if visuals.tiles_connect(tile, snapshot.get_cell(cell.x + dx, cell.y + dy, entry.z)):
							mask |= 1 << bit
						bit += 1
			var local = cell - origin
			contacts.append(profile.contact(mask))
			shade.append({})
			poses.append(Transform3D(Basis.IDENTITY,
				Vector3(local.x * 8.0, 0.0, local.y * 8.0 * FoliageChunkBuilder.GROUND_SCALE)))
	for cell: Vector2i in interiors:
		if not area.has_point(cell): continue
		var profile: ShadowCasterProfile = visuals.interiors.profiles.get(interiors[cell])
		if not profile: continue
		var local = cell - origin
		contacts.append(profile.contact(0))
		shade.append({})
		var root = Vector3(local.x, 0, local.y * FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.CELL_SIZE
		poses.append(Transform3D(Basis.IDENTITY, root))
	for detail: Dictionary in details:
		var cell: Vector2i = detail.cell
		if not area.has_point(cell): continue
		var placement = layout.detail(detail)
		var variant: Dictionary = placement.variant
		var transform: Transform3D = placement.transform
		poses.append(transform)
		contacts.append(variant.contact)
		shade.append(variant.ambient)
	if poses.is_empty(): return PackedByteArray()
	var kernel = TerrainKernel.new()
	var field = kernel.contact_masks(contacts, poses, PIXELS, MARGIN, 1, FoliageChunkBuilder.GROUND_SCALE)
	var canopy = kernel.contact_masks(shade, poses, PIXELS, MARGIN, CANOPY_STRIDE, FoliageChunkBuilder.GROUND_SCALE)
	if field.is_empty() and canopy.is_empty():
		return field
	# Keep contact rows unchanged and place the small canopy field below them.
	# Both have a neighbour border and share one GPU sampler. Empty objects and
	# ocean still allocate no private texture.
	field.resize(FIELD_SIZE * FIELD_HEIGHT)
	if not canopy.is_empty():
		for y in range(CANOPY_SIZE):
			var target = (FIELD_SIZE + y) * FIELD_SIZE
			var source = y * CANOPY_SIZE
			for x in range(CANOPY_SIZE):
				field[target + x] = canopy[source + x]
	return field
