class_name OceanAtlas
extends RefCounted

# Cells index features, not coastlines. All features have bounded influence,
# and are reconstructed by their owner address independently of loading order.
const CELL_SPAN = 16384
const REACH = 3800
const HOME_GAP = 128
const ISLET_GAP = 32

static func random_for(seed_value: int, address: Vector2i, salt: String) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = ("%d:%d:%d:%s" % [seed_value, address.x, address.y, salt]).sha256_text().substr(0, 15).hex_to_int()
	return rng

static func address_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x + CELL_SPAN / 2, CELL_SPAN), WorldTypes.floor_div(cell.y + CELL_SPAN / 2, CELL_SPAN))

static func query(area: Rect2i, seed_value: int, density: float = 1.0) -> Array:
	var first = address_at(area.position - Vector2i.ONE * (REACH + 4000))
	var last = address_at(area.end + Vector2i.ONE * (REACH + 4000))
	var result = []
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var arch = archipelago(Vector2i(x, y), seed_value, density)
			if not arch.is_empty() and arch.bounds.intersects(area):
				result.append(arch)
	return result

static func archipelago(address: Vector2i, seed_value: int, density: float = 1.0) -> Dictionary:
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
			if other.enabled and Vector2(anchor.center - other.center).length() < 12000.0 and (other.priority < anchor.priority or other.priority == anchor.priority and neighbour < address):
				return {}
	var rng = random_for(seed_value, address, "shelves-v1")
	var origin: Vector2i = anchor.center
	var angle = rng.randf_range(0.0, TAU)
	var axis = Vector2.from_angle(angle)
	var normal = axis.orthogonal()
	var span = rng.randf_range(3500.0, 4900.0)
	var bend = rng.randf_range(-1000.0, 1000.0)
	var id = "%d:%d" % [address.x, address.y]
	var ridge = PackedVector2Array()
	for index in range(9):
		var t = index / 8.0
		ridge.append(axis * ((t - 0.5) * span) + normal * (sin(t * PI) * bend + sin(t * TAU) * bend * 0.22))
	var ridges: Array = [ridge]
	# Some shelves fork, others remain long arcs. The same hierarchy controls
	# both the seabed and the distribution of island uplifts on top of it.
	if rng.randf() < 0.65:
		var junction = _along(ridge, rng.randf_range(0.3, 0.7))
		var branch = PackedVector2Array([junction])
		var side = -1.0 if rng.randf() < 0.5 else 1.0
		var tip = junction + normal * side * rng.randf_range(900.0, 1500.0) + axis * rng.randf_range(-650.0, 650.0)
		branch.append(junction.lerp(tip, 0.5) + axis * rng.randf_range(-180.0, 180.0))
		branch.append(tip)
		ridges.append(branch)
	var arch = {"id": id, "address": address, "center": origin, "ridge": ridge, "ridges": ridges,
		"shelf_width": rng.randf_range(580.0, 920.0), "seed": rng.randi_range(0, 2147483647),
		"bounds": Rect2i(origin - Vector2i.ONE * REACH, Vector2i.ONE * (REACH * 2)), "islands": []}
	# Unequal uplifts follow one common, bent ridge. Empty intervals become sea
	# passages; local branches form secondary clusters instead of uniform rings.
	var major_count = rng.randi_range(5, 7)
	for index in range(major_count):
		var t = (index + rng.randf_range(0.05, 0.45)) / major_count
		var point = _along(ridge, t) + normal * rng.randf_range(-110.0, 110.0)
		var radius = rng.randi_range(220, 330) if index % 3 != 2 else rng.randi_range(140, 200)
		if index == 0:
			radius = rng.randi_range(300, 410)
		_add(arch, point, radius, angle + rng.randf_range(-0.9, 0.9), rng, HOME_GAP)
	if ridges.size() > 1:
		_add(arch, _along(ridges[1], rng.randf_range(0.65, 0.95)), rng.randi_range(140, 210), angle + rng.randf_range(-1.4, 1.4), rng, HOME_GAP)
	for _index in range(rng.randi_range(12, 22)):
		for _attempt in range(24):
			var t = rng.randf()
			var branch: PackedVector2Array = ridges[rng.randi_range(0, ridges.size() - 1)]
			var point = _along(branch, t) + normal * rng.randf_range(-650.0, 650.0)
			var radius = rng.randi_range(28, 100)
			if _add(arch, point, radius, angle + rng.randf_range(-1.2, 1.2), rng, ISLET_GAP):
				break
	return arch

static func _anchor(address: Vector2i, seed_value: int, density: float) -> Dictionary:
	var rng = random_for(seed_value, address, "anchors-v1")
	var enabled = rng.randf() <= minf(0.85, density * 0.72) or address == Vector2i.ZERO
	return {"enabled": enabled, "center": address * CELL_SPAN + Vector2i(rng.randi_range(-4000, 4000), rng.randi_range(-4000, 4000)),
		"priority": -1 if address == Vector2i.ZERO else rng.randi()}

static func _along(points: PackedVector2Array, t: float) -> Vector2:
	var location = clampf(t, 0.0, 0.99999) * (points.size() - 1)
	var index = floori(location)
	return points[index].lerp(points[index + 1], location - index)

static func _add(arch: Dictionary, point: Vector2, radius: int, angle: float, rng: RandomNumberGenerator, gap: int) -> bool:
	if point.length() + radius >= REACH - 16:
		return false
	var center = arch.center + Vector2i(point.round())
	for other in arch.islands:
		if Vector2(center - other.center).length() < radius + other.radius + gap:
			return false
	var index = arch.islands.size()
	arch.islands.append({"id": "%s/%d" % [arch.id, index], "archipelago": arch.id,
		"address": arch.address, "center": center, "radius": radius, "angle": angle,
		"bounds": Rect2i(center - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1)),
		"seed": rng.randi_range(0, 2147483647), "habitable": radius >= 140})
	return true

static func recipe_for(id: String, seed_value: int, density: float = 1.0) -> Dictionary:
	var pieces = id.split("/")
	if pieces.size() != 2 or not pieces[1].is_valid_int():
		return {}
	var address = pieces[0].split(":")
	if address.size() != 2 or not address[0].is_valid_int() or not address[1].is_valid_int():
		return {}
	if absi(int(address[0])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN or absi(int(address[1])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN:
		return {}
	var arch = archipelago(Vector2i(int(address[0]), int(address[1])), seed_value, density)
	var index = int(pieces[1])
	if arch.is_empty() or index < 0 or index >= arch.islands.size() or arch.islands[index].id != id:
		return {}
	return arch.islands[index]
