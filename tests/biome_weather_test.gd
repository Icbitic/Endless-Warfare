extends SceneTree

class ClimateView extends WorldRenderer:
	var focus = Vector2i.ZERO
	var solar_vector = Vector3.ZERO
	func view_center_cell() -> Vector2i:
		return focus
	func set_solar_direction(value: Vector3) -> void:
		solar_vector = value

func _initialize() -> void:
	var first = ClimateView.new()
	var second = ClimateView.new()
	first.world = WorldData.new(0,99)
	second.world = WorldData.new(0,100)
	first.focus = WorldGeography.cell_at(0,8)
	second.focus = WorldGeography.cell_at(0,77)
	first.environment.fixed_days = 24.5
	second.environment.fixed_days = 24.5
	for mode in ["clear","cloudy","light_rain","rain","snowy","foggy"]:
		first.set_weather(mode,0.0)
		var manual = first.weather.values.duplicate()
		first.environment.update(first)
		assert(first.weather.mode == mode and first.weather.values == manual,"geographic climate must preserve manual weather")
		first.environment.fixed_days += 0.01
		first.environment.update(first)
		assert(first.weather.values == manual,"solar clock cannot overwrite independent weather")
	second.set_weather("snowy",0.0)
	second.environment.update(second)
	var independent = second.weather.values.duplicate()
	first.set_automatic_weather()
	first.environment.update(first)
	assert(first.weather.mode == first.environment.report.weather)
	assert(second.weather.values == independent and not second.environment.automatic_weather,"changing one region never changes another controller")
	assert(first.presentation.climate_seed == 99.0 and second.presentation.climate_seed == 100.0)
	assert(first.solar_vector != second.solar_vector,"latitude changes solar elevation")
	assert(first.presentation.geographic_climate and second.presentation.geographic_climate)
	assert(second.presentation.climate_sea_ice == independent.ice,"manual frozen-water controls remain available")
	first.focus = WorldGeography.cell_at(0,45)
	first.environment.update(first)
	assert(first.environment.report.region == WorldClimate.Region.TEMPERATE)
	second.environment.enabled = false
	second.environment.update(second)
	assert(second.environment.report.is_empty() and not second.presentation.geographic_climate)
	var clock: WorldClimateController = first.environment
	var tick: int = clock._last_tick
	var adjacent: Vector2i = first.focus + Vector2i.RIGHT
	assert(clock._sample_due(tick, adjacent), "a fixed date follows each requested viewpoint")
	clock.fixed_days = -1.0
	assert(not clock._sample_due(tick, adjacent), "a short pan keeps the sky between solar samples")
	assert(clock._sample_due(tick + 1, adjacent), "the next solar sample uses the new camera position")
	for offset in [Vector2i.RIGHT, Vector2i.UP]:
		assert(clock._sample_due(tick, first.focus + offset * WorldTypes.CHUNK_SIZE), "travel samples the destination immediately")
	clock.invalidate()
	assert(clock._sample_due(tick, first.focus), "changing climate controls forces a sample")
	first.free()
	second.free()
	print("BIOME_WEATHER_RESULT: PASS; six independent modes; climate clock; per-controller state; independent solar and precipitation")
	quit()
