extends RefCounted

# The ear follows the camera, independently of zoom or streaming requests.
# Weight every cell near the listener, including individual trees on odd
# coordinates. Walk the loaded chunks only. Missing streamed chunks would
# otherwise sound like open sea until their terrain arrived.
const Art = preload("res://core/world/settlement_art.gd")
const L = WorldTypes.Layer
const T = WorldTypes.Tile
enum Site { OPEN, VILLAGE, RUIN, CAMP, ORCHARD, STONE }
const SOURCES = {
	"hot-spring": "vent", "mudpot": "vent", "adit": "cavern",
	"wrecked-beacon": "timber", "torn-canopy": "timber", "fallen-mill": "timber",
	"hoist": "timber", "sun-shrine": "chime",
	"crane": "timber", "post-bell": "chime", "storm-bell": "chime",
	"madder-rail": "cloth", "dye-rail": "cloth", "sails": "cloth",
	"flag": "cloth", "laundry": "cloth", "cloth-awning": "cloth",
	"sluice": "sluice", "mill-wheel": "sluice",
}
# The same breeze can reach a loaded gantry, drying silk or a small bell.
# These are quieter than a broken axle or the suspended temple chimes.
const LIGHT_SOURCES = {
	"crane": 0.33, "post-bell": 0.26, "storm-bell": 0.40,
	"madder-rail": 0.55, "dye-rail": 0.55,
}
const GARDEN = ["sage", "cabbages", "radishes", "citrus", "taro", "pumpkin"]
const LOCAL_SOUNDS = ["vent", "cavern", "timber", "chime", "cloth", "sluice"]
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
			Art.Part.DOOR, Art.Part.SIDE_DOOR, Art.Part.STOVE, Art.Part.FORGE, Art.Part.LAMP, Art.Part.HALL, Art.Part.WORKSHOP:
				return Site.VILLAGE
			Art.Part.JAMB, Art.Part.SIDE_JAMB, Art.Part.COLD_STOVE, Art.Part.RUINED, Art.Part.REMAINS:
				return Site.RUIN
	elif outside in ["apple-tree", "pear-tree", "sluice", "fruit-crate", "mill-wheel", "grape-vine", "rice", "barley"]:
		return Site.ORCHARD
	elif outside in ["hot-spring", "basalt-spires", "adit", "quarry-face", "sun-gate", "sun-shrine", "guardian"]:
		return Site.STONE
	elif outside in ["wrecked-beacon", "fallen-mill", "torn-canopy"]:
		return Site.RUIN
	elif outside in ["market-scales", "cloth-awning", "hoist"]:
		return Site.VILLAGE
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

static func _audible(key: String, world: WorldData, p: Vector2i, roof: int) -> bool:
	if key == "cloth": return not world.content.has_flag(roof, BuiltinContent.Flag.PROVIDES_SHELTER)
	return key != "sluice" or Art.water_outlet(world, p) >= 0

# Adjacent pieces share one voice. Its position follows their weighted
# centre, while its level comes from the strongest audible piece.
static func _source(sources: Dictionary[String, Vector3], key: String, level: float, dx: int) -> void:
	var sum: Vector3 = sources.get(key, Vector3.ZERO)
	sources[key] = Vector3(maxf(sum.x, level), sum.y + level, sum.z + level * dx)

# The front in foliage_wind travels two cells east for one south. A lane
# can be open overhead and still lie in the lee of the neighbouring houses.
# Follow a narrow fan upwind. A gap or the end of a wall admits some air.
static func _windbreak(world: WorldData, point: Vector2i) -> float:
	var shelter := 0.0
	for slope in [0.0, 0.5, 1.0]:
		for step in range(1, 7):
			var wall := point - Vector2i(step, roundi(step * slope))
			if world.get_cell(wall.x, wall.y, L.WALL) >= 0:
				shelter += (7.0 - step) / 18.0
				break
	return shelter

static func surroundings(world: WorldData, center: Vector2i) -> Dictionary:
	var shore := 0.0
	var pond := 0.0
	var spring := 0.0
	var spring_weight := 0.0
	var spring_x := 0.0
	var trees := 0.0
	var grass := 0.0
	var crops := 0.0
	var paving := 0.0
	var site := Site.OPEN
	var tradition := 0
	var nearest_land := REACH * REACH
	var nearest_room := SITE_REACH * SITE_REACH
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
	var sources: Dictionary[String, Vector3] = {}
	var total := 0.0
	var roof := 0.0
	var eave := 0.0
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
			if not chunk and world.is_streamed(): continue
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
					if distance_sq > 0 and distance_sq < 25 and roof < 1.0:
						var cover := chunk.get_cell(local, L.ROOF)
						if world.content.has_flag(cover, BuiltinContent.Flag.PROVIDES_SHELTER):
							eave = maxf(eave, 1.0 - sqrt(distance_sq) * 0.2)
					# A trading house can have its own tradition. Elsewhere
					# use the nearest loaded land, including unbuilt islands.
					if distance_sq <= nearest_room and not chunk.settlement.is_empty() and chunk.settlement[i] >= Art.FIRST_REGIONAL:
						tradition = chunk.settlement[i] - Art.FIRST_REGIONAL + 1
						nearest_room = distance_sq
						nearest_land = 0
					elif distance_sq < nearest_land and chunk.terrain[i] != T.WATER:
						tradition = chunk.tradition
						nearest_land = distance_sq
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
						# A cook's pot of herbs alone doesn't turn a camp into a farm.
						var planted := outside in GARDEN and chunk.get_cell(local, L.FLOOR) == T.TILLED_SOIL
						if distance_sq <= nearest:
							var clue := Site.ORCHARD if planted else _site(id, outside)
							# Debris can rest on surviving floorboards. Rebuilding
							# the cell clears the fitting along with its drawing.
							if clue != Site.OPEN:
								site = clue
								nearest = distance_sq
						if outside in ["apple-tree", "pear-tree", "old-growth", "citrus"]: trees += weight
						elif planted or outside in ["barley", "rice", "grape-vine"]: crops += weight
						if distance_sq < SITE_REACH * SITE_REACH and SOURCES.has(outside) and chunk.get_cell(local, L.WALL) < 0:
							var key: String = SOURCES[outside]
							if _audible(key, world, Vector2i(x, y), chunk.get_cell(local, L.ROOF)):
								var proximity := 1.0 - float(distance_sq) / (SITE_REACH * SITE_REACH)
								var level := proximity * proximity * _transmission(world, center, d)
								level *= float(LIGHT_SOURCES.get(outside, 1.0))
								if key == "cloth" or outside in LIGHT_SOURCES:
									level *= 1.0 - 0.75 * _windbreak(world, Vector2i(x, y))
								_source(sources, key, level, d.x)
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
						elif outside in ["trail-tent", "cloth-awning"] and distance_sq < CANVAS_RADIUS * CANVAS_RADIUS:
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
						# A short creak close to exposed timber over the water.
						# Keep a sound pier much quieter than a broken mill.
						if distance_sq < 36 and not chunk.objects.is_empty() and chunk.get_cell(local, L.PATH) == T.BRIDGE:
							var near := 1.0 - float(distance_sq) / 36.0
							_source(sources, "timber", 0.23 * near * near * _transmission(world, center, d), d.x)
						if not chunk.water_bodies.is_empty() and chunk.water_bodies[i] == WorldTypes.WaterBody.POND:
							pond += weight
							pond_x += weight * d.x
						else:
							shore += weight
							shore_x += weight * d.x
					else:
						var path := chunk.get_cell(local, L.PATH)
						if path == T.STONE_ROAD or path == T.CEMENT_ROAD:
							if not world.content.has_flag(chunk.get_cell(local, L.ROOF), BuiltinContent.Flag.PROVIDES_SHELTER):
								paving += weight
						elif path < 0 and chunk.terrain[i] == T.LAND and chunk.get_cell(local, L.FLOOR) < 0:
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
	var levels := {}
	for key in LOCAL_SOUNDS:
		var sum: Vector3 = sources.get(key, Vector3.ZERO)
		levels[key] = sum.x
		balance[key] = _balance(sum.z, sum.y, SITE_REACH)
	var music: String = BuiltinContent.REGIONAL_MUSIC[tradition - 1] if tradition else ""
	return {"music": music, "local": levels, "hearth": hearth, "sea": shore * norm, "pond": pond * norm, "spring": spring,
		"canvas": canvas, "leaves": trees * norm, "paving": paving * norm,
		"grass": grass * norm, "crops": crops * norm, "roof": roof, "eave": eave, "lee": _windbreak(world, center),
		"site": site, "balance": balance}

static func _balance(moment: float, weight: float, radius: int) -> float:
	if weight <= 0.0: return 0.0
	return clampf(0.68 * moment / (weight * radius), -0.26, 0.26)

static func gains(nearby: Dictionary, weather: Dictionary, sea_ice: float, overview: float, wind_strength := 1.0, climate: Dictionary = {}) -> Dictionary:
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
	var local_wind: float = breeze * (1.0 - 0.52 * nearby.lee * distance)
	var shower := distance * sqrt(float(weather.rain))
	var canvas: float = nearby.canvas * (1.0 - nearby.roof)
	# Open paving and the canopy trade places with a share of the broad
	# rain bed. After a cold night a thaw can keep the trees dripping.
	var wet_stone: float = smoothstep(0.0, 0.19, nearby.paving) * (1.0 - weather.snow_cover)
	var thaw := smoothstep(0.0, 4.0, climate.get("temperature_now", 0.0)) * float(weather.snow_cover)
	var canopy := forest * lerpf(0.50, 1.0, climate.get("moisture", 0.5)) * (1.0 - wet_stone)
	# Rain can still fall from the eaves onto paving or drip in a thaw.
	# Crossfade the same recording when a crown meets the edge of a roof.
	var drips := maxf(canopy, nearby.eave * 0.78)
	var flow := float(nearby.local.sluice) * (1.0 - smoothstep(0.08, 0.30, weather.ice))
	# Wind through planted rows replaces the quieter open-grass recording
	# level locally. Damp leaves respond less than dry heads of grain.
	var field := smoothstep(0.002, 0.052, nearby.get("crops", 0.0))
	var warmth := smoothstep(-2.0, 12.0, climate.get("temperature_now", 15.0))
	var rustle := lerpf(0.56, 0.35, climate.get("moisture", 0.5)) * warmth
	var meadow := lerpf(nearby.grass * 0.38, rustle, field)
	var open_air: float = (1.0 - nearby.roof) * (1.0 - canvas)
	return {
		"cloth": distance * (1.0 - nearby.roof) * (1.0 - 0.6 * weather.rain) * (1.0 - 0.6 * weather.snow_cover) * nearby.local.cloth * smoothstep(0.23, 1.15, breeze) * 0.50,
		"sluice": outside * flow * 0.53,
		"paving": shower * open_air * wet_stone * 0.97,
		"runoff": distance * open_air * drips * maxf(sqrt(weather.rain), thaw * 0.55) * 0.72,
		"hearth": distance * nearby.hearth * 0.89,
		"vent": outside * nearby.local.vent * 0.61,
		"cavern": outside * nearby.local.cavern * (0.56 + 0.21 * weather.rain),
		"timber": outside * nearby.local.timber * smoothstep(0.12, 1.0, breeze) * 0.37,
		"chime": outside * nearby.local.chime * smoothstep(0.05, 0.70, breeze) * 0.46,
		"eaves": shower * nearby.roof * 0.77,
		"leaves": outside * forest * local_wind * 0.72 * (1.0 - weather.snow_cover * 0.63) * (1.0 - weather.rain * 0.38),
		"meadow": outside * meadow * (1.0 - forest) * local_wind * (1.0 - weather.snow_cover) * (1.0 - weather.rain),
		"wash": outside * shore * (0.66 + 0.14 * breeze),
		"pond": outside * pool * (0.29 + 0.10 * breeze) * (1.0 - 0.38 * maxf(spring, flow)),
		"spring": outside * spring * 0.61 * (1.0 - 0.4 * weather.rain),
		"canvas": shower * canvas * 0.85,
		"rain": shower * (1.0 - nearby.roof * 0.83 - canvas * 0.32) * (1.0 - open_air * (wet_stone * 0.35 + drips * 0.24)),
		"wind": (0.135 + outside * (0.18 + 0.35 * weather.snow - 0.14 * forest)) * local_wind,
	}
