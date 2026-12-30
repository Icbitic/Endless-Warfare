extends SceneTree

var failures = 0
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("WORLD_GEOGRAPHY: "+message)

func _rainy_days(latitude: int, middle: int) -> int:
	var count := 0
	for lon in range(-180,180,30):
		var point := Vector2(WorldGeography.cell_at(lon,latitude))
		for day in range(middle - 12, middle + 12):
			var report := WorldClimate.sample(point, 12345, day + 0.67)
			if report.weather in ["rain", "light_rain"]: count += 1
	return count

func _initialize() -> void:
	var width = WorldGeography.CIRCUMFERENCE
	var half = width/2
	check(WorldGeography.wrap_x(half) == -half and WorldGeography.wrap_x(-half-1) == half-1,"longitude joins in both directions")
	check(WorldGeography.canonical(Vector2i(width+17,200000)) == Vector2i(17,WorldGeography.HALF_HEIGHT-1),"wrap longitude and bound latitude")
	check(WorldGeography.valid_cell([-half,-196608]) and not WorldGeography.valid_cell([half,0]) and not WorldGeography.valid_cell([0,196608]),"authoritative cells have one canonical address")
	var windows = WorldGeography.wrapped_windows(Rect2i(half-64,-16,128,32))
	check(windows.size() == 2 and windows[0].bounds.size.x == 64 and windows[1].bounds.position.x == -half and windows[1].offset.x == width,"wrapped map reads retain their display translation")
	var morning = WorldGeography.solar(Vector2.ZERO,0.25)
	var noon = WorldGeography.solar(Vector2.ZERO,0.5)
	var evening = WorldGeography.solar(Vector2.ZERO,0.75)
	var night = WorldGeography.solar(Vector2.ZERO,0.0)
	check(morning.direction.x > .99 and evening.direction.x < -.99,"sun rises in the east and sets in the west")
	check(noon.elevation > 89.0 and night.elevation < -89.0 and night.energy == 0.0,"equinox noon and midnight")
	check(absf(WorldGeography.solar(Vector2(width/4,0),0.0).solar_hour-6.0) < 0.001,"longitude sets local time")
	check(WorldGeography.solar(Vector2(WorldGeography.cell_at(0,75)),24.0).elevation > 0.0,"northern summer midnight sun")
	check(WorldGeography.solar(Vector2(WorldGeography.cell_at(0,-75)),24.5).elevation < 0.0,"southern winter polar night")
	for lat in [-80,-60,-30,0,30,60,80]:
		var point = Vector2(WorldGeography.cell_at(179.9,lat))
		var a = WorldClimate.sample(point,99,12.3)
		var b = WorldClimate.sample(point+Vector2(width,0),99,12.3)
		check(absf(a.temperature_now-b.temperature_now)<0.0001 and absf(a.sea_ice-b.sea_ice)<0.0001 and a.biome == b.biome and a.weather == b.weather,"climate is periodic across longitude")
	check(WorldClimate.normals(Vector2.ZERO,99).temperature > 24.0,"warm equatorial climate")
	var polar = WorldClimate.sample(Vector2(WorldGeography.cell_at(0,81)),99,72.5)
	check(polar.sea_ice > .95 and polar.forest == 0.0,"cold polar ocean freezes; trees stop at the climatic treeline")
	check(absf(polar.sea_ice-WorldClimate.sample(Vector2(WorldGeography.cell_at(0,81)),99,72.51).sea_ice)<.01,"thermal storage suppresses hourly ice flicker")
	for side in [1, -1]:
		var summer := 24 if side > 0 else 72
		var winter := 96 - summer
		check(_rainy_days(14 * side, summer) > 1.8 * _rainy_days(14 * side, winter), "rain belt crosses hemispheres")
		check(_rainy_days(35 * side, winter) > _rainy_days(35 * side, summer), "winter storm season away from the tropics")
		check(_rainy_days(75 * side, winter) == 0, "cold fronts bring snow in polar winter")
	var rainforest := WorldClimate.normals(Vector2.ZERO, 99)
	var dawn := {"solar_hour":6.0,"elevation":0.0}
	var afternoon := {"solar_hour":16.0,"elevation":30.0}
	check(WorldClimate._weather(rainforest, dawn, 4, -0.65, 19) == "foggy", "damp air at dawn")
	check(WorldClimate._weather(rainforest, afternoon, 4, -0.65, 27) != "foggy", "afternoon clears the mist")
	check(WorldClimate._weather(rainforest, dawn, 4, 0.10, 19) == "light_rain", "edge of a shower")
	check(WorldClimate._weather(rainforest, afternoon, 4, 0.10, 27) == "rain", "stronger afternoon showers")
	for step in [1,4,8,16,256,1024]:
		var copies = width / MapPages.span(step)
		check(MapPages.key(Vector2i(copies-1,0),step) == MapPages.key(Vector2i(-1,0),step),"pages join at longitude wrap")
	print("WORLD_GEOGRAPHY_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
