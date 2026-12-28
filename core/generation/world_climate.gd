class_name WorldClimate
extends RefCounted

# Cheap, deterministic climate fields, periodic in longitude. Biomes use
# long-term climate; current weather and the solar hour never change species.
enum Biome { TROPICAL, DRY_WOODLAND, TEMPERATE, BOREAL, TUNDRA, POLAR }
enum Region { EQUATORIAL, SUBTROPICAL, TEMPERATE, COLD, POLAR }
const REGION_NAMES = ["Equatorial", "Subtropical", "Temperate", "Cold / subpolar", "Polar"]
const REGION_LATITUDES = [8.0, 25.0, 45.0, 61.0, 77.0]
const WOODLAND_BLEND = Vector2(53.0,57.0)
const DRY_WOODLAND_MOISTURE = 0.54
const NAMES = ["Tropical woodland","Dry woodland","Temperate woodland","Boreal woodland","Tundra","Polar"]

static func _rainfall(lat: float, longitude_angle: float, phase: float) -> float:
	return clampf(0.61+cos(lat*PI/30.0)*0.19+sin(longitude_angle*5.0+phase+lat*0.04)*0.16,0.12,0.98)

static func moisture_at(cell: Vector2, seed_value: int) -> float:
	return _rainfall(WorldGeography.latitude(cell.y), cell.x/WorldGeography.CIRCUMFERENCE*TAU, float(posmod(seed_value,997))/997.0*TAU)

static func normals(cell: Vector2, seed_value: int) -> Dictionary:
	var lat = WorldGeography.latitude(cell.y)
	var latitude_fraction = absf(lat)/90.0
	var longitude_angle = cell.x/WorldGeography.CIRCUMFERENCE*TAU
	var phase = float(posmod(seed_value,997))/997.0*TAU
	var current = sin(longitude_angle*3.0+lat*0.031+phase)*cos(longitude_angle-lat*0.023)*3.2
	var temperature = 28.0-57.0*pow(absf(lat)/90.0,1.4)+current
	var rainfall = _rainfall(lat, longitude_angle, phase)
	var biome = Biome.TEMPERATE
	if temperature > 19.0: biome = Biome.TROPICAL if rainfall > 0.52 else Biome.DRY_WOODLAND
	elif temperature > 5.0: biome = Biome.DRY_WOODLAND if rainfall < 0.44 else Biome.TEMPERATE
	elif temperature > -10.0: biome = Biome.BOREAL
	elif temperature > -20.0: biome = Biome.TUNDRA
	else: biome = Biome.POLAR
	# Taper tree establishment across the climatic treeline, not a row of IDs.
	var forest = smoothstep(-12.0,-2.0,temperature)*lerpf(0.28,1.0,minf(rainfall/0.75,1.0))
	forest *= 1.0-smoothstep(66.0,70.0,absf(lat))
	var region = region_at(lat)
	var ground = summer_meadow(lat,rainfall)
	return {"latitude":lat,"temperature":temperature,"moisture":rainfall,"current":current,
		"biome":biome,"name":NAMES[biome],"ground":ground,"forest":forest,
		"region":region,"region_name":REGION_NAMES[region],
		"season_amplitude":lerpf(1.5,12.0,latitude_fraction)}

static func region_at(latitude_degrees: float) -> int:
	var latitude = absf(latitude_degrees)
	if latitude < 15.0: return Region.EQUATORIAL
	if latitude < 35.0: return Region.SUBTROPICAL
	if latitude < 55.0: return Region.TEMPERATE
	if latitude < 70.0: return Region.COLD
	return Region.POLAR

static func woodland_region(cell: Vector2i, seed_value: int) -> int:
	# Latitude labels remain geographical bands. Native tree and understory
	# appearances mix across the temperate/boreal fringe instead of drawing a
	# straight species boundary. This never changes a tree's logical cell/ID.
	var latitude = absf(WorldGeography.latitude(cell.y))
	var region = region_at(latitude)
	if latitude <= WOODLAND_BLEND.x or latitude >= WOODLAND_BLEND.y: return region
	var cold = smoothstep(WOODLAND_BLEND.x,WOODLAND_BLEND.y,latitude)
	var roll = WorldTypes.coordinate_hash(WorldGeography.wrap_x(cell.x),cell.y,seed_value+813)/2147483648.0
	return Region.COLD if roll < cold else Region.TEMPERATE

static func planting_profile(profile: TerrainGenerationProfile, climate: Dictionary) -> void:
	# The temperate profile is the original woodland. Other regions change
	# establishment and spacing, while retaining the same flat island geometry.
	match climate.region:
		Region.EQUATORIAL:
			profile.tree_density = minf(0.6,profile.tree_density*lerpf(1.1,1.65,climate.moisture))
			# Fewer standing snags under wet canopy. Dry patches still carry
			# the local moisture penalty, and the root spacing is unchanged.
			profile.dead_tree_ratio *= lerpf(1.0,0.45,smoothstep(0.52,0.74,climate.moisture))
			# Smaller broadleaf trees form the woodland; occasional mature
			# crowns receive their own wider spacing in VegetationPass.
			profile.tree_spacing = maxf(profile.tree_spacing,lerpf(3.6,2.8,smoothstep(0.50,0.75,climate.moisture)))
			profile.bush_density = minf(0.10,profile.bush_density*1.5)
			profile.mud_density = minf(3.0,profile.mud_density*lerpf(0.8,1.65,climate.moisture))
		Region.SUBTROPICAL:
			var wet = smoothstep(0.38,0.68,climate.moisture)
			profile.tree_density *= lerpf(0.38,1.0,wet)
			profile.tree_spacing = maxf(profile.tree_spacing,lerpf(7.0,3.0,wet))
			profile.forest_scale = roundi(lerpf(72.0,float(profile.forest_scale),wet))
			profile.bush_density *= lerpf(0.65,1.0,wet)
			profile.mud_density *= lerpf(0.12,1.0,wet)
		Region.COLD:
			profile.tree_density *= climate.forest*0.9
			profile.tree_spacing = maxf(profile.tree_spacing,lerpf(4.2,3.0,climate.forest))
			profile.forest_scale = maxi(profile.forest_scale,68)
			profile.bush_density *= 0.3*climate.forest
			profile.mud_density *= 0.65
		Region.POLAR:
			profile.tree_density = 0.0
			profile.bush_density = 0.0
			profile.mud_density *= 0.3

static func seasonal_temperature(climate: Dictionary, days: float) -> float:
	# Maritime thermal lag: the warmest/coldest water follows the solstice.
	var season = sin(TAU*(days/WorldGeography.YEAR_DAYS-0.08))
	return climate.temperature+season*signf(climate.latitude)*climate.season_amplitude

static func sample(cell: Vector2, seed_value: int, days: float) -> Dictionary:
	var result = normals(cell,seed_value)
	var sun = WorldGeography.solar(cell,days)
	var seasonal = seasonal_temperature(result,days)
	var daily = cos((sun.solar_hour-15.0)*TAU/24.0)*lerpf(1.2,3.5,1.0-result.moisture)
	var longitude_angle = cell.x/WorldGeography.CIRCUMFERENCE*TAU
	var front = sin(days*TAU/4.7+longitude_angle*17.0+seed_value)*sin(days*TAU/7.3+cell.y/6000.0)
	var temperature = seasonal+daily+front*2.0
	# A deterministic history integral supplies persistence across camera jumps
	# and clients. Thermal storage prevents hourly freeze/thaw flickering.
	var cold = 0.0
	var snow = 0.0
	for index in range(16):
		var past = seasonal_temperature(result,days-float(index)*0.5)
		cold += maxf(-1.8-past,0.0)
		snow += maxf(1.0-past,0.0)
	var ice = smoothstep(10.0,160.0,cold)
	var cover = smoothstep(8.0,120.0,snow)*lerpf(0.55,1.0,result.moisture)
	var wet = front > lerpf(0.75,0.15,result.moisture)
	var weather = ("snowy" if temperature < 0.5 else "rain") if wet else ("cloudy" if front > -0.2 else "clear")
	if not wet and result.moisture > 0.66 and sun.solar_hour < 8.0 and front < -0.4: weather = "foggy"
	result.merge({"temperature_now":temperature,"snow_cover":cover,"ice":ice,
		"sea_ice":ice*smoothstep(48.0,70.0,absf(result.latitude)),"weather":weather,"solar":sun,"days":days})
	return result

const SPECIES_SALT = 811
const EQUATORIAL_PALMS = 0.16
const EQUATORIAL_MATURE = 0.20
const SUBTROPICAL_PALMS = 0.14
const SUBTROPICAL_MATURE = 0.15

static func _emergent(roll: float, palm: float, mature: float) -> bool:
	return roll >= palm and roll < palm + mature

# Spacing only needs the large-crown decision. Leave the choice of small
# silhouette and its neighbourhood pattern to the renderer.
# The native stand pass needs only these two roll limits per latitude
# and whether rainfall can veto a large crown. Use integer half-open
# intervals to preserve the exact species decision at either endpoint.
static func crown_bands(first_y: int, rows: int) -> PackedInt32Array:
	var result = PackedInt32Array()
	result.resize(rows * 3)
	for i in range(rows):
		var region = region_at(WorldGeography.latitude(first_y + i))
		if region > Region.SUBTROPICAL: continue
		var equator = region == Region.EQUATORIAL
		var palm = EQUATORIAL_PALMS if equator else SUBTROPICAL_PALMS
		var mature = EQUATORIAL_MATURE if equator else SUBTROPICAL_MATURE
		result[i * 3] = ceili(palm * 2147483648.0)
		result[i * 3 + 1] = ceili((palm + mature) * 2147483648.0)
		result[i * 3 + 2] = int(not equator)
	return result

static func tropical_emergent(cell: Vector2i, seed_value: int) -> bool:
	cell.x = WorldGeography.wrap_x(cell.x)
	var roll = WorldTypes.coordinate_hash(cell.x, cell.y, seed_value + SPECIES_SALT) / 2147483648.0
	match region_at(WorldGeography.latitude(cell.y)):
		Region.EQUATORIAL:
			return _emergent(roll, EQUATORIAL_PALMS, EQUATORIAL_MATURE)
		Region.SUBTROPICAL:
			return _emergent(roll, SUBTROPICAL_PALMS, SUBTROPICAL_MATURE) and moisture_at(Vector2(cell), seed_value) >= DRY_WOODLAND_MOISTURE
	return false

static func _rainforest_tree(cell: Vector2i, seed_value: int, roll: float, palm: float, mature: float, small: float) -> String:
	# The large crowns reserve space during generation. Keep their exact
	# roots, then distribute the smaller silhouettes across the gaps.
	if _emergent(roll, palm, mature): return "tropical"
	var remaining = 1.0 - mature
	var jitter = (roll if roll < palm else roll - mature) / remaining
	# Transpose the pattern so species and their drawings vary on different axes.
	var draw = WorldTypes.patch_sample(Vector2i(cell.y, cell.x), seed_value + 817, jitter) * remaining
	if draw < palm: return "palm"
	if draw < palm + small: return "tropical-small"
	return "tropical-small-wide" if draw < palm + 2.0 * small else "tropical-round"

static func species(cell: Vector2i, seed_value: int, sheltered_coast: bool = false) -> String:
	cell.x = WorldGeography.wrap_x(cell.x)
	var roll = WorldTypes.coordinate_hash(cell.x,cell.y,seed_value + SPECIES_SALT)/2147483648.0
	match woodland_region(cell,seed_value):
		Region.EQUATORIAL:
			if sheltered_coast and moisture_at(Vector2(cell),seed_value) > 0.55: return "mangrove"
			return _rainforest_tree(cell, seed_value, roll, EQUATORIAL_PALMS, EQUATORIAL_MATURE, 0.22)
		Region.SUBTROPICAL:
			var climate = normals(Vector2(cell),seed_value)
			if sheltered_coast and climate.moisture > 0.62 and climate.temperature > 17.0: return "mangrove"
			if climate.moisture < DRY_WOODLAND_MOISTURE:
				if roll < 0.16: return "juniper"
				return "acacia-young" if roll < 0.48 else "acacia"
			return _rainforest_tree(cell, seed_value, roll, SUBTROPICAL_PALMS, SUBTROPICAL_MATURE, 0.23)
		Region.COLD: return "spruce-young" if roll < 0.30 else "spruce"
		Region.POLAR: return ""
	return "grove"

static func tree_species(world: WorldData, cell: Vector2i) -> String:
	return tree_species_at(world.chunks,cell,cell+world.climate_offset,world.climate_seed)

static func tree_species_at(chunks: Dictionary, cell: Vector2i, geographic: Vector2i, seed_value: int) -> String:
	var warm = absf(WorldGeography.latitude(geographic.y)) < 35.0
	return species(geographic,seed_value,warm and _marine_shelter(chunks,cell))

static func tree_preset(species_name: String) -> String:
	if species_name == "grove": return "woodland:tree"
	# Young broadleaves share a footprint. Deal their drawings together so
	# one stand can use the full range of silhouettes. The rarer mature
	# broadleaves still use their own spacing and larger crowns.
	match species_name:
		"tropical-small", "tropical-small-wide", "tropical-round": return "biome:tropical-subcanopy"
	# Naturally generated polar islands are treeless. Give an explicitly
	# planted or legacy TREE cell the same physical representation in all views.
	return "biome:spruce-young" if species_name.is_empty() else "biome:"+species_name

static func mangrove_site(world: WorldData, cell: Vector2i) -> bool:
	return _marine_shelter(world.chunks,cell)

static func _ground_tile(chunks: Dictionary, cell: Vector2i) -> int:
	var coords = WorldData.chunk_at(cell)
	if not chunks.has(coords): return WorldTypes.Tile.WATER
	var local = cell-coords*WorldTypes.CHUNK_SIZE
	return chunks[coords].terrain[local.y*WorldTypes.CHUNK_SIZE+local.x]

static func _marine_shelter(chunks: Dictionary, cell: Vector2i) -> bool:
	# Both live chunk data and overview snapshots contain the same terrain and
	# basin fields. A freshwater pond cannot establish a marine tree.
	if _ground_tile(chunks,cell) != WorldTypes.Tile.MUD: return false
	var marine = false
	var shelter = 0
	for offset: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN,
			Vector2i(-1,-1),Vector2i(1,-1),Vector2i(-1,1),Vector2i(1,1)]:
		var near: Vector2i = cell+offset*2
		var coords = WorldData.chunk_at(near)
		var chunk = chunks.get(coords)
		if chunk != null and not chunk.water_bodies.is_empty() and _ground_tile(chunks,near) == WorldTypes.Tile.WATER:
			var local = near-coords*WorldTypes.CHUNK_SIZE
			if chunk.water_bodies[local.y*WorldTypes.CHUNK_SIZE+local.x] == WorldTypes.WaterBody.OCEAN: marine = true
		if _ground_tile(chunks,cell+offset*6) in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD]: shelter += 1
	return marine and shelter >= 5

# Display pigments of summer vegetation in open light. Cold and dry shifts
# taper over several degrees, so adjacent islands share the same transition.
static func summer_meadow(latitude_degrees: float, moisture: float) -> Color:
	var latitude = absf(latitude_degrees)
	var temperate = Color("95b66c")
	var dry = (1.0-smoothstep(0.43,0.62,moisture))*smoothstep(9.0,19.0,latitude)
	var warm = Color("84b272").lerp(Color("c8b36d"),dry)
	var meadow = warm.lerp(temperate,smoothstep(30.0,38.0,latitude))
	meadow = meadow.lerp(Color("87a879"),smoothstep(52.0,62.0,latitude))
	return meadow.lerp(Color("a2ac87"),smoothstep(66.0,77.0,latitude))
