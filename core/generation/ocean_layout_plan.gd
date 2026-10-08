class_name OceanLayoutPlan
extends RefCounted

# Cheap, immutable geography independent of ownership and loading coordinates.
# Circular envelopes constrain complete landforms, never cut their coastlines.
static func create(size: int, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var rng = RandomNumberGenerator.new()
	rng.seed = ("%d:ocean-layout-v1" % seed_value).sha256_text().substr(0, 8).hex_to_int()
	var margin = profile.ocean_margin(size) + 4
	var count = clampi(roundi(size * size / 4194304.0 * profile.ocean_density), 2, OceanLayoutPass.MAX_ARCHIPELAGOS)
	var radius = size / sqrt(float(count)) * 0.28
	var passage = maxi(48, roundi(size * 0.12))
	var arches = []
	var groups = []
	for _index in range(count):
		var extent = radius * rng.randf_range(0.82, 1.12)
		var placed = {}
		for _retry in range(12):
			placed = _place_circle(rng, Vector2.ONE * (size * 0.5), size * 0.5 - margin, extent, passage, arches, true)
			if not placed.is_empty():
				break
			extent *= 0.92
		if placed.is_empty():
			continue
		var arch = {"id": arches.size(), "center": placed.center, "radius": extent, "bounds": _bounds(Vector2i(placed.center.round()), ceili(extent)), "island_groups": []}
		arches.append(arch)
		var members = rng.randi_range(2, 4)
		var local = []
		var crossing = maxi(OceanLayoutPass.ISLAND_GROUP_GAP, roundi(extent * 0.22))
		for member in range(members):
			var group_radius = maxf(18.0, extent * (rng.randf_range(0.48, 0.56) if member == 0 else rng.randf_range(0.25, 0.38)))
			var site = {}
			for _retry in range(10):
				site = _place_circle(rng, placed.center, extent, group_radius, crossing, local, false)
				if not site.is_empty():
					break
				group_radius *= 0.91
				if group_radius < 18.0:
					break
			if site.is_empty():
				continue
			var r = maxi(18, floori(group_radius))
			var center = Vector2i(site.center.round())
			var group = {"id": groups.size(), "archipelago": arch.id, "center": center, "radius": r,
				"bounds": _bounds(center, r), "seed": rng.randi_range(0, 2147483647)}
			groups.append(group)
			local.append(group)
			arch.island_groups.append(group.id)
	var start: Dictionary = groups[0]
	for group in groups:
		if Vector2(group.center).distance_squared_to(Vector2.ONE * size * 0.5) < Vector2(start.center).distance_squared_to(Vector2.ONE * size * 0.5):
			start = group
	return {"archipelagos": arches, "island_groups": groups, "start": start.center, "ocean_passage": passage}

static func _place_circle(rng: RandomNumberGenerator, center: Vector2, envelope: float, radius: float, gap: float, occupied: Array, square: bool) -> Dictionary:
	for _attempt in range(160):
		var offset: Vector2
		if square:
			offset = Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * (envelope - radius)
		else:
			var distance = rng.randf_range(0.8, 1.0) if occupied.is_empty() else sqrt(rng.randf())
			offset = Vector2.from_angle(rng.randf_range(0.0, TAU)) * distance * (envelope - radius)
		var candidate = center + offset
		var fits = true
		for other in occupied:
			if candidate.distance_to(Vector2(other.center)) < radius + other.radius + gap:
				fits = false
				break
		if fits:
			return {"center": candidate}
	return {}

static func _bounds(center: Vector2i, radius: int) -> Rect2i:
	return Rect2i(center - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1))
