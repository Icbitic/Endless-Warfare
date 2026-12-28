class_name WorldGeography
extends RefCounted

# A cylindrical address space. Native cells remain square and islands flat.
# Multiples of the regional planning span, chunk size and noise periods keep
# storage, coarse maps and the seam on the same lattice.
const CIRCUMFERENCE = 786432 # 32 regional columns; 98,304 native pixels per region.
const HALF_HEIGHT = 98304
const MAX_LATITUDE = 90.0
const DAY_SECONDS = 1200.0
const YEAR_DAYS = 96.0
const AXIAL_TILT = 23.44
const EPOCH_UNIX = 1792713600.0

static func wrap_x(x: int) -> int:
	return posmod(x + CIRCUMFERENCE / 2, CIRCUMFERENCE) - CIRCUMFERENCE / 2

static func canonical(cell: Vector2i) -> Vector2i:
	return Vector2i(wrap_x(cell.x),clampi(cell.y,-HALF_HEIGHT,HALF_HEIGHT-1))

static func canonical_chunk(chunk: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(wrap_x(chunk.x*32),32),chunk.y)

static func longitude(x: float) -> float:
	return fposmod(x / CIRCUMFERENCE * 360.0 + 180.0,360.0)-180.0

static func latitude(y: float) -> float:
	return clampf(-y / HALF_HEIGHT * MAX_LATITUDE,-MAX_LATITUDE,MAX_LATITUDE)

static func cell_at(longitude_degrees: float, latitude_degrees: float) -> Vector2i:
	return canonical(Vector2i(roundi(longitude_degrees / 360.0 * CIRCUMFERENCE),roundi(-latitude_degrees / MAX_LATITUDE * HALF_HEIGHT)))

static func clock_days() -> float:
	return (Time.get_unix_time_from_system()-EPOCH_UNIX)/DAY_SECONDS

static func solar(cell: Vector2, days: float) -> Dictionary:
	# Local east/up/south components of the solar vector. Equivalent to the
	# astronomical hour-angle/latitude/declination equations (NOAA solcalc).
	var lat = deg_to_rad(latitude(cell.y))
	var lon = longitude(cell.x)
	var phase = TAU * days / YEAR_DAYS
	var declination = deg_to_rad(AXIAL_TILT) * sin(phase)
	var hour = fposmod(days*24.0+lon/15.0,24.0)
	var angle = (hour-12.0)*PI/12.0
	var east = -cos(declination)*sin(angle)
	var up = sin(lat)*sin(declination)+cos(lat)*cos(declination)*cos(angle)
	var north = cos(lat)*sin(declination)-sin(lat)*cos(declination)*cos(angle)
	var toward = Vector3(east,up,-north).normalized()
	var elevation = rad_to_deg(asin(clampf(up,-1.0,1.0)))
	var daylight = smoothstep(-5.0,8.0,elevation)
	var warmth = 1.0-smoothstep(0.0,25.0,elevation)
	return {"latitude":rad_to_deg(lat),"longitude":lon,"solar_hour":hour,
		"zone_hours":clampi(roundi(lon/15.0),-12,12),"direction":toward,
		"elevation":elevation,"azimuth":fposmod(rad_to_deg(atan2(east,north)),360.0),
		"energy":daylight,"ambient":lerpf(0.18,1.0,smoothstep(-12.0,15.0,elevation)),
		"colour":Color.WHITE.lerp(Color(1.0,0.75,0.50),warmth*0.65),"declination":declination}

static func wrapped_windows(area: Rect2i) -> Array[Dictionary]:
	# Canonical reads with the translation required by an unwrapped viewport.
	var result: Array[Dictionary] = []
	var y0 = maxi(area.position.y,-HALF_HEIGHT)
	var y1 = mini(area.end.y,HALF_HEIGHT)
	if y1 <= y0: return result
	var x = area.position.x
	while x < area.end.x:
		var canonical_x = wrap_x(x)
		var width = mini(area.end.x-x,CIRCUMFERENCE/2-canonical_x)
		result.append({"bounds":Rect2i(canonical_x,y0,width,y1-y0),"offset":Vector2i(x-canonical_x,0)})
		x += width
	return result

static func valid_cell(value: Variant) -> bool:
	if not DataChecks.pair(value,-CIRCUMFERENCE/2,CIRCUMFERENCE/2-1,true): return false
	return value[1] >= -HALF_HEIGHT and value[1] < HALF_HEIGHT

static func valid_chunk(value: Variant) -> bool:
	if not GameProtocol.chunk_coords(value): return false
	return valid_cell([int(value[0])*32,int(value[1])*32])
