class_name WorldClimateController
extends RefCounted

# One shared solar/climate model for native terrain and the strategic map.
# Fixed dates are a review control; gameplay uses the common UTC-derived clock.
var enabled = true
var automatic_weather = true
var fixed_days = -1.0
var report: Dictionary = {}
var _last_tick = -1
var _last_cell = Vector2i(2147483647,2147483647)
var _last_enabled = false
var _weather_target: Dictionary = {}

# The same solar vector drives every caster. The sky carries the indirect
# light after sunset, when a direct beam would shine up through the ground.
const NEUTRAL_SKY = Vector4(1.0, 1.0, 1.0, 0.0)

static func illumination(climate: Dictionary) -> Dictionary:
	var solar: Dictionary = climate.solar
	var altitude: float = solar.elevation
	var evening = smoothstep(-0.6, 0.6, -solar.direction.x)
	var latitude = absf(climate.latitude)
	var polar = smoothstep(38.0, 76.0, latitude)
	var tropical = 1.0 - smoothstep(10.0, 36.0, latitude)
	var dry = (1.0 - smoothstep(0.33, 0.64, climate.moisture)) * (1.0 - polar)
	# Thermal lag and opposite hemispheres follow the same calendar as snow.
	var season = WorldClimate.seasonal_temperature(climate, climate.days) - climate.temperature
	var winter = smoothstep(1.5, 9.0, -season)
	var summer = smoothstep(1.5, 9.0, season)

	# Indirect RGB is linear. W exchanges a little local pigment for sky
	# colour at equal luminance. Ink stays dark and snow still reads as snow.
	var night = Vector4(0.61, 0.67, 1.82, 0.57)
	night = night.lerp(Vector4(0.51, 0.92, 1.61, 0.42), tropical * (1.0 - dry))
	night = night.lerp(Vector4(0.69, 0.92, 2.20, 0.52), polar)
	var twilight = Vector4(0.88, 1.21, 2.30, 0.40).lerp(Vector4(1.22, 0.98, 2.07, 0.46), evening)
	var horizon = Vector4(0.96, 1.12, 2.1, 0.39).lerp(Vector4(1.10, 0.97, 1.88, 0.49), evening)
	var day = Vector4(0.95, 1.02, 1.14, 0.03)
	day += Vector4(-0.10, 0.14, 0.15, 0.0) * tropical
	day += Vector4(0.18, 0.00, -0.16, 0.02) * dry
	day += Vector4(-0.04, 0.04, 0.30, 0.08) * winter
	day += Vector4(0.05, 0.02, -0.1, 0.0) * summer
	var leaves = -cos(TAU * climate.days / WorldGeography.YEAR_DAYS) * signf(climate.latitude)
	var autumn = smoothstep(0.0, 1.0, leaves) * (1.0 - tropical)
	var sky = night.lerp(twilight, smoothstep(-16.0, -5.0, altitude))
	sky = sky.lerp(horizon, smoothstep(-6.0, 0.5, altitude))
	sky = sky.lerp(day, smoothstep(-0.5, 12.0, altitude))
	var ambient = lerpf(0.55 + polar * 0.06, 1.04, smoothstep(-15.0, 6.0, altitude))

	# Fade in the sun above the horizon where a directional shadow can land.
	var direct = smoothstep(2.9, 9.0, altitude) * lerpf(1.19, 1.0, smoothstep(7.0, 31.0, altitude))
	var white = Color(1.0, 1.0, 0.97).lerp(Color(0.985, 1.0, 1.0), winter)
	white = white.lerp(Color(1.0, 0.97, 0.90), dry)
	var low = Color(1.0, 0.845, 0.64).lerp(Color(1.0, 0.72, 0.515), evening)
	low = low.lerp(Color(1.0, 0.935, 0.84), winter * (0.4 + 0.6 * polar))
	white = white.lerp(Color(1.0, 0.947, 0.872), autumn)
	var sun = white.lerp(low, 1.0 - smoothstep(5.0, 32.0 + 5.0 * dry, altitude))
	var belt = smoothstep(-10.0, 0.5, altitude) * (1.0 - smoothstep(1.0, 12.0, altitude))
	var afterglow = Vector3(1.06,0.48,0.20).lerp(Vector3(1.54,0.42,0.06), evening)
	afterglow *= belt * (1.0 - polar * winter * 0.84)
	var dusk = Vector4(afterglow.x, afterglow.y, afterglow.z, 1.0 - smoothstep(-5.0, 12.0, altitude))

	# Reuse the same directional light and shadow grid under moonlight.
	# Exchange azimuths while both sources are below the visible threshold.
	var direction: Vector3 = solar.direction
	if altitude < 0.0:
		var moon = smoothstep(0.0, 8.0, -altitude)
		direction.y = -direction.y
		direction = direction.rotated(Vector3.UP, PI * moon)
		var phase = 0.5 + 0.5 * cos(TAU * climate.days / 12.0)
		direct = lerpf(0.055, 0.155, phase) * smoothstep(8.0, 24.0, -altitude)
		sun = Color(0.50, 0.74, 1.0)
	return {"sky": sky, "fill": ambient, "sun": sun, "energy": direct, "twilight": dusk, "direction": direction}

# A short pan should not relight the forest and its mirror every cell.
# Sample the live sky at 5 Hz and update immediately after long jumps.
func _sample_due(tick: int, cell: Vector2i) -> bool:
	if tick != _last_tick: return true
	if fixed_days >= 0.0: return cell != _last_cell
	var travel := (cell - _last_cell).abs()
	return maxi(travel.x, travel.y) >= WorldTypes.CHUNK_SIZE

func update(renderer: WorldRenderer) -> void:
	var active = enabled and renderer.world.climate_enabled
	if active != _last_enabled:
		_last_enabled = active
		renderer.set_presentation_parameter("geographic_climate",active)
		if not active:
			renderer.weather.set_sky(NEUTRAL_SKY, Vector4.ZERO)
			renderer.set_presentation_parameter("world_season", Vector4.ZERO)
		_last_tick = -1
	if not active:
		report.clear()
		return
	var days = fixed_days if fixed_days >= 0.0 else WorldGeography.clock_days()
	var cell = renderer.view_center_cell() + renderer.world.climate_offset
	var tick = int(days*WorldGeography.DAY_SECONDS*5.0)
	if not _sample_due(tick, cell): return
	_last_tick = tick
	_last_cell = cell
	report = WorldClimate.sample(Vector2(cell),renderer.world.climate_seed,days)
	var light = illumination(report)
	var orbit = TAU * fposmod(days,WorldGeography.YEAR_DAYS) / WorldGeography.YEAR_DAYS
	renderer.set_presentation_parameter("world_season", Vector4(-cos(orbit),-sin(orbit),report.latitude,report.moisture))
	renderer.weather.set_sky(light.sky, light.twilight)
	renderer.sun_color = light.sun
	renderer.sun_energy = light.energy
	renderer.ambient_fill = light.fill
	renderer.set_solar_direction(light.direction)
	var weather = renderer.weather
	var target: Dictionary = weather.PRESETS[report.weather].duplicate()
	# Keep the manual presets exact. In automatic weather, warm rain
	# brings wisps of mist and the cooler storm belt has stronger winds.
	var damp := smoothstep(0.55, 0.85, report.moisture)
	var warm := smoothstep(8.0, 24.0, report.temperature_now)
	var westerlies := 1.0 - smoothstep(5.0, 28.0, absf(absf(report.latitude) - 51.0))
	target.fog += snappedf(damp * warm * target.rain * 0.24, 0.025)
	target.wind = snappedf(target.wind * (0.82 + westerlies * 0.33), 0.025)
	target.snow_cover = report.snow_cover
	target.ice = report.ice
	# Quantise only accumulated weather, never solar direction. Weather changes
	# interpolate through the existing controller instead of popping on travel.
	target.snow_cover = snappedf(target.snow_cover,0.01)
	target.ice = snappedf(target.ice,0.01)
	if automatic_weather and target != _weather_target:
		weather.blend_to(report.weather,target,0.0 if _weather_target.is_empty() else 4.0)
		_weather_target = target.duplicate()
	weather.apply()
	renderer.set_presentation_parameter("climate_auto_weather",automatic_weather)
	renderer.set_presentation_parameter("climate_sea_ice",float(report.sea_ice) if automatic_weather else float(weather.values.ice))
	var drift = smoothstep(55.0,72.0,absf(float(report.latitude)))
	renderer.set_presentation_parameter("climate_snow_drift",snappedf(drift,0.02))
	renderer.set_presentation_parameter("world_solar_days",fposmod(days,WorldGeography.YEAR_DAYS))
	renderer.set_presentation_parameter("climate_seed",float(renderer.world.climate_seed))

func invalidate() -> void:
	_last_tick = -1
	_last_cell = Vector2i(2147483647,2147483647)
	_weather_target.clear()
