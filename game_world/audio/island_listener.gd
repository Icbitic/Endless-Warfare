extends RefCounted

# The ear follows the camera, independently of zoom or streaming requests.
# Weight every cell near the listener, including individual trees on odd
# coordinates. Walk the loaded chunks only. Missing streamed chunks would
# otherwise sound like open sea until their terrain arrived.
const Art = preload("res://core/world/settlement_art.gd")
const L = WorldTypes.Layer
const T = WorldTypes.Tile
enum Site { OPEN, VILLAGE, RUIN, CAMP }
const SITE_REACH := 10
const REACH := 12
const SPRING_RADIUS := 7
const CANVAS_RADIUS := 6
const SIDE := WorldTypes.CHUNK_SIZE

# Shelves and tables can outlast a village. Look for the fittings
# that change with occupancy, including the threshold left by a door.
static func _site(id: int, outside: String) -> Site:
	if Art.indoor(id):
		match id - Art.INTERIOR:
			Art.Part.DOOR, Art.Part.SIDE_DOOR, Art.Part.STOVE, Art.Part.FORGE, Art.Part.LAMP:
				return Site.VILLAGE
			Art.Part.JAMB, Art.Part.SIDE_JAMB, Art.Part.COLD_STOVE, Art.Part.RUINED:
				return Site.RUIN
	elif outside == "trail-tent":
		return Site.CAMP
	elif outside in ["column", "arch", "ivy-post", "rubble", "debris", "fallen-signal"]:
		return Site.RUIN
	return Site.OPEN

# Only existing working fires carry sound. A single gain for the nearest
# source keeps rows of ovens at the same level as one cottage stove.
static func _is_fire(id: int) -> bool:
	if Art.indoor(id):
		return id - Art.INTERIOR in [Art.Part.STOVE, Art.Part.FORGE]
	return Art.exterior(id) in ["bread-oven", "forge"]

# Roof coverage alone cannot distinguish two rooms under one roof.
# Follow the short line to an audible fire using loaded cells only.
static func _barrier(world: WorldData, p: Vector2i) -> float:
	var key := WorldData.chunk_at(p)
	var chunk: WorldChunkData = world.chunks.get(key)
	if not chunk: return 0.25
	var local := p - key * SIDE
	if chunk.get_cell(local,L.WALL) >= 0: return 0.25
	if not chunk.settlement.is_empty():
		var part: int = chunk.settlement[Art.CELLS + local.y * SIDE + local.x] - Art.INTERIOR
		if part == Art.Part.DOOR or part == Art.Part.SIDE_DOOR: return 0.5
	return 1.0

static func _transmission(world: WorldData, center: Vector2i, delta: Vector2i) -> float:
	var steps := maxi(absi(delta.x), absi(delta.y))
	var prev := center
	var level := 1.0
	for i in range(1, steps + 1):
		var p := center + Vector2i((Vector2(delta) * (float(i) / steps)).round())
		if i < steps: level = minf(level, _barrier(world, p))
		# A diagonal can pass either side of a post, but not a sealed corner.
		if p.x != prev.x and p.y != prev.y:
			level = minf(level, maxf(_barrier(world, Vector2i(p.x,prev.y)), _barrier(world, Vector2i(prev.x,p.y))))
		prev = p
	return level

static func surroundings(world: WorldData, center: Vector2i) -> Dictionary:
	var shore := 0.0
	var pond := 0.0
	var spring := 0.0
	var spring_weight := 0.0
	var spring_x := 0.0
	var trees := 0.0
	var grass := 0.0
	var site := Site.OPEN
	var nearest := SITE_REACH * SITE_REACH
	var marker := false
	var thatch := Vector2i.MAX
	var ring := Vector2i.MAX
	var canvas := 0.0
	var canvas_weight := 0.0
	var canvas_x := 0.0
	var hearth := 0.0
	var fire_weight := 0.0
	var fire_x := 0.0
	var shore_x := 0.0
	var pond_x := 0.0
	var total := 0.0
	var roof := 0.0
	if world.contains(center):
		# A small listener footprint gives a soft threshold across a doorway.
		for off: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var cell := center + off
			var tile := world.get_cell(cell.x, cell.y, L.ROOF)
			if world.content.has_flag(tile, BuiltinContent.Flag.PROVIDES_SHELTER):
				roof += 0.5 if off == Vector2i.ZERO else 0.125
	var area := world.clip_area(Rect2i(center, Vector2i.ONE).grow(REACH - 1))
	var chunks := WorldTypes.chunk_footprint(area)
	for cy in range(chunks.position.y, chunks.end.y):
		for cx in range(chunks.position.x, chunks.end.x):
			var coords := Vector2i(cx, cy)
			var chunk: WorldChunkData = world.chunks.get(coords)
			if not chunk and world.is_procedural(): continue
			var corner := coords * SIDE
			var part := area.intersection(Rect2i(corner, Vector2i.ONE * SIDE))
			for y in range(part.position.y, part.end.y):
				for x in range(part.position.x, part.end.x):
					var local := Vector2i(x,y) - corner
					var d := Vector2i(x,y) - center
					var distance_sq := d.length_squared()
					var weight := 1.0 - float(distance_sq) / (REACH * REACH)
					if weight <= 0.0: continue
					weight *= weight
					total += weight
					if not chunk:
						shore += weight
						shore_x += weight * d.x
						continue
					var i := local.y * SIDE + local.x
					if not chunk.settlement.is_empty() and chunk.settlement[Art.CELLS + i] > Art.YARD:
						var id: int = chunk.settlement[Art.CELLS + i]
						var outside := Art.exterior(id)
						# A pilgrim's marker can be closer than the tent. Only use
						# ambiguous props when there is no stronger clue nearby.
						if distance_sq <= SITE_REACH * SITE_REACH:
							match outside:
								"stele": marker = true
								"thatch": thatch = d
								"fire-ring": ring = d
						if distance_sq <= nearest:
							var clue := _site(id, outside)
							# Debris can rest on surviving floorboards. Rebuilding
							# the cell clears the fitting along with its drawing.
							if clue != Site.OPEN:
								site = clue
								nearest = distance_sq
						# The eye is one cell below the rock, even when no
						# channel reaches a pond. Only the bubbling source pans.
						if outside in ["wellspring", "travertine"]:
							var eye := d + Vector2i.DOWN
							var falloff := 1.0 - float(eye.length_squared()) / (SPRING_RADIUS * SPRING_RADIUS)
							if falloff > 0.0 and chunk.get_cell(local, L.WALL) < 0 and chunk.get_cell(local, L.FLOOR) < 0:
								var flow := falloff * falloff * falloff * _transmission(world, center, eye)
								spring = maxf(spring, flow)
								spring_weight += flow
								spring_x += flow * eye.x
						elif outside == "trail-tent" and distance_sq < CANVAS_RADIUS * CANVAS_RADIUS:
							var falloff := 1.0 - float(distance_sq) / (CANVAS_RADIUS * CANVAS_RADIUS)
							var drops := falloff * falloff * _transmission(world, center, d)
							canvas = maxf(canvas, drops)
							canvas_weight += drops
							canvas_x += drops * d.x
						elif distance_sq < 64 and _is_fire(id) and chunk.get_cell(local, L.WALL) < 0:
							var indoor := Art.indoor(id)
							if indoor == (chunk.get_cell(local, L.FLOOR) >= 0):
								var gain := pow(1.0 - distance_sq / 64.0, 3.0) * _transmission(world, center, d)
								gain *= lerpf(0.25, 1.0, roof) if indoor else lerpf(1.0, 0.25, roof)
								hearth = maxf(hearth, gain)
								fire_weight += gain
								fire_x += gain * d.x
					if chunk.terrain[i] == T.WATER:
						if not chunk.water_bodies.is_empty() and chunk.water_bodies[i] == WorldTypes.WaterBody.POND:
							pond += weight
							pond_x += weight * d.x
						else:
							shore += weight
							shore_x += weight * d.x
					elif chunk.terrain[i] == T.LAND and chunk.get_cell(local, L.FLOOR) < 0:
						grass += weight
					match chunk.get_cell(local, L.PLANT):
						T.TREE: trees += weight
						T.BUSH: trees += weight * 0.35
	if site == Site.OPEN:
		# A palm shelter and its cold fire ring mark a desert stop.
		if thatch != Vector2i.MAX and ring != Vector2i.MAX and thatch.distance_squared_to(ring) <= 36:
			site = Site.CAMP
		elif marker:
			site = Site.RUIN
	var norm := 1.0 / maxf(1.0, total)
	# Use the acoustic centre, so passing two fires never swaps sides
	# abruptly. A broad coast stays centred when water surrounds us.
	var balance := {
		"wash": _balance(shore_x, shore, REACH),
		"pond": _balance(pond_x, pond, REACH),
		"spring": _balance(spring_x, spring_weight, SPRING_RADIUS),
		"hearth": _balance(fire_x, fire_weight, 8),
		"canvas": _balance(canvas_x, canvas_weight, CANVAS_RADIUS),
	}
	return {"hearth": hearth, "sea": shore * norm, "pond": pond * norm, "spring": spring,
		"canvas": canvas, "leaves": trees * norm,
		"grass": grass * norm, "roof": roof, "site": site, "balance": balance}

static func _balance(moment: float, weight: float, radius: int) -> float:
	if weight <= 0.0: return 0.0
	return clampf(0.68 * moment / (weight * radius), -0.26, 0.26)

static func gains(nearby: Dictionary, weather: Dictionary, sea_ice: float, overview: float, wind_strength := 1.0) -> Dictionary:
	var forest := smoothstep(0.0, 0.048, nearby.leaves)
	var near_sea := smoothstep(0.0, 0.43, nearby.sea)
	# At sea the nearest breaking wave recedes. A pond has its own quieter lapping.
	var beach := near_sea * (1.0 - 0.52 * smoothstep(0.60, 1.0, nearby.sea))
	var shore := beach * (1.0 - smoothstep(0.03, 0.92, sea_ice))
	var pool := smoothstep(0.0, 0.36, nearby.pond) * (1.0 - smoothstep(0.05, 0.83, weather.ice))
	# Let the pond recede locally. The painted current stops at 30% ice.
	var spring := float(nearby.spring) * (1.0 - smoothstep(0.08, 0.30, weather.ice))
	var distance := 1.0 - overview
	var outside: float = distance * (1.0 - 0.77 * nearby.roof)
	var breeze := clampf(weather.wind * wind_strength, 0.0, 1.6)
	var shower := distance * sqrt(float(weather.rain))
	var canvas: float = nearby.canvas * (1.0 - nearby.roof)
	return {
		"hearth": distance * nearby.hearth * 0.89,
		"eaves": shower * nearby.roof * 0.77,
		"leaves": outside * forest * breeze * 0.72 * (1.0 - weather.snow_cover * 0.63) * (1.0 - weather.rain * 0.38),
		"meadow": outside * nearby.grass * (1.0 - forest) * breeze * 0.38 * (1.0 - weather.snow_cover) * (1.0 - weather.rain),
		"wash": outside * shore * (0.66 + 0.14 * breeze),
		"pond": outside * pool * (0.29 + 0.10 * breeze) * (1.0 - 0.38 * spring),
		"spring": outside * spring * 0.61 * (1.0 - 0.4 * weather.rain),
		"canvas": shower * canvas * 0.85,
		"rain": shower * (1.0 - nearby.roof * 0.83 - canvas * 0.32),
		"wind": (0.135 + outside * (0.18 + 0.35 * weather.snow - 0.14 * forest)) * breeze,
	}
