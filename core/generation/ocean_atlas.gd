class_name OceanAtlas
extends RefCounted

# Cells index features, not coastlines. All features have bounded influence,
# and are reconstructed by their owner address independently of loading order.
const CELL_SPAN = 24576
const ANCHOR_JITTER = 6000
const MIN_SEPARATION = 18000
const REACH = 6400
const HOME_GAP = 128
const ISLET_GAP = 32
const PLACEMENT_BUCKET = 512

static func random_for(seed_value: int, address: Vector2i, salt: String) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = ("%d:%d:%d:%s" % [seed_value, address.x, address.y, salt]).sha256_text().substr(0, 15).hex_to_int()
	return rng

static func address_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x + CELL_SPAN / 2, CELL_SPAN), WorldTypes.floor_div(cell.y + CELL_SPAN / 2, CELL_SPAN))

static func query(area: Rect2i, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Array:
	var first = address_at(area.position - Vector2i.ONE * (REACH + ANCHOR_JITTER))
	var last = address_at(area.end + Vector2i.ONE * (REACH + ANCHOR_JITTER))
	var result = []
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var arch = archipelago(Vector2i(x, y), seed_value, density, island_scale)
			if not arch.is_empty() and arch.bounds.intersects(area):
				result.append(arch)
	return result

static func archipelago(address: Vector2i, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Dictionary:
	var anchor = _anchor(address, seed_value, density)
	if not anchor.enabled:
		return {}
	# Local priority thinning permits large jitter without nearby archipelagos
	# colliding. Neither selection nor spacing depends on exploration order.
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbour = address + Vector2i(x, y)
			if neighbour == address:
				continue
			var other = _anchor(neighbour, seed_value, density)
			if other.enabled and Vector2(anchor.center - other.center).length() < MIN_SEPARATION and (other.priority < anchor.priority or other.priority == anchor.priority and neighbour < address):
				return {}
	return _build_archipelago(address, seed_value, anchor.center, island_scale)

static func _anchor(address: Vector2i, seed_value: int, density: float) -> Dictionary:
	var rng = random_for(seed_value, address, "anchors-v2")
	var enabled = rng.randf() <= minf(0.85, density * 0.72) or address == Vector2i.ZERO
	return {"enabled": enabled, "center": address * CELL_SPAN + Vector2i(rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER), rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER)),
		"priority": -1 if address == Vector2i.ZERO else rng.randi()}

static func _add(arch: Dictionary, point: Vector2, radius: int, angle: float, rng: RandomNumberGenerator, gap: int, island_scale: float) -> bool:
	# Home eligibility follows the geographic role, independent of final size.
	# Scaling land leaves the archipelago ridges and ocean distances untouched.
	var habitable = radius >= 140
	radius = maxi(8, roundi(radius * island_scale))
	if point.length() + radius >= REACH - 16:
		return false
	var center = arch.center + Vector2i(point.round())
	var bounds = Rect2i(center - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1))
	# Reserve complete chunk footprints before terrain detail is generated.
	# Conservative bounds preserve the authored coast and forbid mixed-island chunks.
	var footprint = _chunk_footprint(bounds)
	var nearby = {}
	for bucket in _buckets_for(bounds.grow(gap + WorldTypes.CHUNK_SIZE)):
		for index in arch._placement.get(bucket, []):
			nearby[index] = true
	for index in nearby:
		var other: Dictionary = arch.islands[index]
		if Vector2(center - other.center).length() < radius + other.radius + gap or footprint.intersects(_chunk_footprint(other.bounds)):
			return false
	var index = arch.islands.size()
	arch.islands.append({"id": "%s/%d" % [arch.id, index], "archipelago": arch.id,
		"address": arch.address, "center": center, "radius": radius, "angle": angle,
		"bounds": bounds,
		"seed": rng.randi_range(0, 2147483647), "habitable": habitable})
	for bucket in _buckets_for(bounds):
		if not arch._placement.has(bucket):
			arch._placement[bucket] = []
		arch._placement[bucket].append(index)
	return true

static func _buckets_for(bounds: Rect2i) -> Array[Vector2i]:
	var first = Vector2i(WorldTypes.floor_div(bounds.position.x, PLACEMENT_BUCKET), WorldTypes.floor_div(bounds.position.y, PLACEMENT_BUCKET))
	var last = Vector2i(WorldTypes.floor_div(bounds.end.x - 1, PLACEMENT_BUCKET), WorldTypes.floor_div(bounds.end.y - 1, PLACEMENT_BUCKET))
	var result: Array[Vector2i] = []
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			result.append(Vector2i(x, y))
	return result

static func recipe_for(id: String, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Dictionary:
	var pieces = id.split("/")
	if pieces.size() != 2 or not pieces[1].is_valid_int():
		return {}
	var address = pieces[0].split(":")
	if address.size() != 2 or not address[0].is_valid_int() or not address[1].is_valid_int():
		return {}
	if absi(int(address[0])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN or absi(int(address[1])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN:
		return {}
	var arch = archipelago(Vector2i(int(address[0]), int(address[1])), seed_value, density, island_scale)
	var index = int(pieces[1])
	if arch.is_empty() or index < 0 or index >= arch.islands.size() or arch.islands[index].id != id:
		return {}
	return arch.islands[index]

static func _build_archipelago(address: Vector2i, seed_value: int, origin: Vector2i, island_scale: float) -> Dictionary:
	var rng = random_for(seed_value, address, "island-clusters-v2")
	var id = "%d:%d" % [address.x, address.y]
	var arch = {"id": id, "address": address, "center": origin, "ridges": [], "groups": [],
		"reach": REACH, "shelf_width": rng.randf_range(700.0, 1000.0), "seed": rng.randi_range(0, 2147483647),
		"bounds": Rect2i(origin - Vector2i.ONE * REACH, Vector2i.ONE * (REACH * 2)), "islands": [], "_placement": {}}
	var centers = _group_centers(rng)
	for index in range(centers.size()):
		var center: Vector2 = centers[index]
		var axes = Vector2(rng.randf_range(1000.0, 1350.0), rng.randf_range(750.0, 1050.0))
		var angle = rng.randf_range(0.0, TAU)
		var pockets: Array[Vector2] = [Vector2.ZERO]
		for _pocket in range(rng.randi_range(2, 4)):
			pockets.append(Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(0.3, 0.65))
		var group = {"id": "%s/g%d" % [id, index], "center": origin + Vector2i(center.round()),
			"axes": axes, "angle": angle, "pockets": pockets, "islands": []}
		arch.groups.append(group)
		# Shelf lobes describe depth beneath the clusters, independently of how
		# their islands are placed. Geography does not have to follow a ridge.
		var axis = Vector2.from_angle(angle) * axes.x * 0.55
		arch.ridges.append(PackedVector2Array([center - axis, center, center + axis]))
		var homes = rng.randi_range(3, 4)
		for home in range(homes):
			var radius = rng.randi_range(220, 320)
			if index == 0 and home == 0:
				radius = rng.randi_range(340, 440)
			for attempt in range(64):
				var point = center if index == 0 and home == 0 and attempt == 0 else _group_point(group, origin, rng)
				if _add_group_island(arch, group, point, radius, rng, HOME_GAP, island_scale, true):
					break
		# Most islands are unclaimed. Medium islands give the cluster visual
		# weight; smaller islands form uneven pockets around and between them.
		for _island in range(rng.randi_range(26, 34)):
			for _attempt in range(48):
				if _add_group_island(arch, group, _group_point(group, origin, rng), rng.randi_range(160, 260), rng, ISLET_GAP, island_scale):
					break
		for _islet in range(rng.randi_range(26, 36)):
			for _attempt in range(48):
				if _add_group_island(arch, group, _group_point(group, origin, rng), rng.randi_range(45, 110), rng, ISLET_GAP, island_scale):
					break
	# Sparse outliers stretch particular coasts without putting a uniform ring
	# or hard rectangular border around the whole grouping.
	for _outlier in range(rng.randi_range(16, 28)):
		for _attempt in range(32):
			var group: Dictionary = arch.groups[rng.randi_range(0, arch.groups.size() - 1)]
			var point = Vector2(group.center - origin) + Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(1400.0, 2400.0)
			if _add(arch, point, rng.randi_range(55, 140), rng.randf_range(0.0, TAU), rng, ISLET_GAP, island_scale):
				break
	arch.erase("_placement")
	return arch

static func _group_centers(rng: RandomNumberGenerator) -> Array[Vector2]:
	# One bent, branching growth rule produces wide clusters, crooked chains,
	# open crescents and unequal lobes. Continuous parameters avoid fixed shapes.
	var count = rng.randi_range(6, 9)
	var spine_count = rng.randi_range(3, 5)
	var span = rng.randf_range(6000.0, 8000.0)
	var bend = rng.randf_range(-0.55, 0.55) * span
	var twist = rng.randf_range(-0.12, 0.12) * span
	var breadth = rng.randf_range(1600.0, 3600.0)
	var side_bias = rng.randf_range(0.25, 0.85)
	var orientation = rng.randf_range(0.0, TAU)
	var centers: Array[Vector2] = []
	var positions: Array[float] = []
	for index in range(spine_count):
		positions.append(float(index) / (spine_count - 1) - 0.5)
	positions.sort_custom(func(a, b): return absf(a) < absf(b))
	for position in positions:
		var t = position + rng.randf_range(-0.045, 0.045)
		var point = Vector2(t * span, (4.0 * t * t - 0.45) * bend + sin(t * TAU) * twist)
		centers.append(point.rotated(orientation))
	for index in range(spine_count, count):
		var candidate = Vector2.ZERO
		var best = Vector2.ZERO
		var best_clearance = -INF
		# Pick the best free branch if a dense grouping exhausts its attempts;
		# never clamp centers onto an artificial circle or duplicate a parent.
		for _attempt in range(64):
			var parent = centers[rng.randi_range(0, centers.size() - 1)]
			var side = -1.0 if rng.randf() < side_bias else 1.0
			var direction = orientation + side * PI * 0.5 + rng.randf_range(-0.95, 0.95)
			candidate = parent + Vector2.from_angle(direction) * rng.randf_range(1450.0, breadth)
			if candidate.length() > REACH - 1500:
				continue
			var clearance = INF
			for other in centers:
				clearance = minf(clearance, candidate.distance_to(other))
			if clearance > best_clearance:
				best = candidate
				best_clearance = clearance
			if clearance >= 1450.0:
				break
		if best_clearance >= 1100.0:
			centers.append(best)
	return centers

static func _group_point(group: Dictionary, origin: Vector2i, rng: RandomNumberGenerator) -> Vector2:
	var pocket: Vector2 = group.pockets[rng.randi_range(0, group.pockets.size() - 1)]
	var offset = pocket + Vector2(rng.randfn(0.0, 0.31), rng.randfn(0.0, 0.31))
	return Vector2(group.center - origin) + (offset * group.axes).rotated(group.angle)

static func _add_group_island(arch: Dictionary, group: Dictionary, point: Vector2, radius: int, rng: RandomNumberGenerator, gap: int, island_scale: float, home_role: bool = false) -> bool:
	if not _add(arch, point, radius, rng.randf_range(0.0, TAU), rng, gap, island_scale):
		return false
	var recipe: Dictionary = arch.islands.back()
	recipe.habitable = home_role
	recipe.group = group.id
	group.islands.append(recipe.id)
	return true

static func _chunk_footprint(bounds: Rect2i) -> Rect2i:
	var first = WorldData.chunk_at(bounds.position)
	var last = WorldData.chunk_at(bounds.end - Vector2i.ONE)
	return Rect2i(first, last - first + Vector2i.ONE)
