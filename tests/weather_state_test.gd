extends SceneTree

const Weather = preload("res://game_world/rendering/world_weather.gd")
var failures = 0
func _initialize() -> void:
	var weather = Weather.new()
	weather.select("light_rain",4.0)
	weather.advance(2.0)
	check(is_equal_approx(weather.values.rain,Weather.PRESETS.light_rain.rain * 0.5),"halfway blend")
	var interrupted = weather.values.duplicate()
	weather.select("foggy",2.0)
	check(weather.values == interrupted,"interrupted transitions begin at the current appearance")
	weather.advance(20.0)
	check(weather.values == Weather.PRESETS.foggy,"exact target after long frame")
	weather.select("clear",0.0)
	check(weather.values == Weather.PRESETS.clear,"clear restores baseline multipliers")
	weather.select("light_rain",0.0,0.0)
	check(weather.values == Weather.PRESETS.clear,"zero strength restores clear")
	weather.select("unrecognised",0.0)
	check(weather.mode == "clear","invalid mode falls back safely")
	weather.select("snowy",4.0)
	weather.advance(2.0)
	check(is_equal_approx(weather.values.snow,Weather.PRESETS.snowy.snow * 0.5),"snowfall blends independently of rain")
	check(is_equal_approx(weather.values.snow_cover,Weather.PRESETS.snowy.snow_cover * 0.5),"snow cover accumulates during the weather transition")
	check(is_equal_approx(weather.values.ice,Weather.PRESETS.snowy.ice * 0.5),"ice coverage blends with cold weather")
	weather.select("clear",0.0)
	check(weather.values.snow == 0.0 and weather.values.snow_cover == 0.0 and weather.values.ice == 0.0,"clear removes snow, settled cover and ice")
	check(Weather.PRESETS.keys() == ["clear","cloudy","light_rain","rain","snowy","foggy"],"requested modes")
	print("WEATHER_STATE ","PASS" if failures == 0 else "FAIL")
	quit(failures)

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("WEATHER_STATE: " + message)
