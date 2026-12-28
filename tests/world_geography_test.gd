extends SceneTree

var failures = 0
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("WORLD_GEOGRAPHY: "+message)

func _initialize() -> void:
	var width = WorldGeography.CIRCUMFERENCE
	var half = width/2
	check(WorldGeography.wrap_x(half) == -half and WorldGeography.wrap_x(-half-1) == half-1,"longitude joins in both directions")
	check(WorldGeography.canonical(Vector2i(width+17,200000)) == Vector2i(17,WorldGeography.HALF_HEIGHT-1),"wrap longitude and bound latitude")
	check(WorldGeography.valid_cell([-half,-98304]) and not WorldGeography.valid_cell([half,0]) and not WorldGeography.valid_cell([0,98304]),"authoritative cells have one canonical address")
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
		check(absf(a.temperature_now-b.temperature_now)<0.0001 and absf(a.sea_ice-b.sea_ice)<0.0001 and a.biome == b.biome,"climate is periodic across longitude")
	check(WorldClimate.normals(Vector2.ZERO,99).temperature > 24.0,"warm equatorial climate")
	var polar = WorldClimate.sample(Vector2(WorldGeography.cell_at(0,81)),99,72.5)
	check(polar.sea_ice > .95 and polar.forest == 0.0,"cold polar ocean freezes; trees stop at the climatic treeline")
	check(absf(polar.sea_ice-WorldClimate.sample(Vector2(WorldGeography.cell_at(0,81)),99,72.51).sea_ice)<.01,"thermal storage suppresses hourly ice flicker")
	var profile = TerrainGenerationProfile.new()
	var a = WorldRegionPlanner.at(Vector2i.ZERO,99,profile)
	var b = WorldRegionPlanner.at(Vector2i(32,0),99,profile)
	check(a.id == b.id and a.center+Vector2i(width,0) == b.center,"regional identity and placement join across wrap")
	var kernel = TerrainKernel.new()
	for point in [Vector2i(half-16,0),Vector2i(-half+16,25000)]:
		var a_height = kernel.call("elevation_grid",point,Vector2i.ONE,99,[],1)
		var b_height = kernel.call("elevation_grid",point+Vector2i(width,0),Vector2i.ONE,99,[],1)
		check(a_height == b_height,"native ocean basin joins across wrap")
	print("WORLD_GEOGRAPHY_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
