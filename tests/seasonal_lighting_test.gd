extends SceneTree

var failures = 0

func check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		if failures <= 8: push_error("SEASONAL LIGHT: " + reason)

func light(latitude: float, days: float, longitude: float = 0.0) -> Dictionary:
	var point = WorldGeography.cell_at(longitude,latitude)
	return WorldClimateController.illumination(WorldClimate.sample(Vector2(point),99,days))

func _initialize() -> void:
	var noon = light(45,0.5)
	var midnight = light(45,0.0)
	check(noon.energy > 0.95 and noon.twilight.w == 0.0, "bright noon switches off outdoor lights")
	check(midnight.energy > 0.0 and midnight.energy < 0.2 and midnight.twilight.w == 1.0,
		"night has dim moonlight and full lamps")
	check(midnight.sun.b > midnight.sun.r and midnight.sky.z > noon.sky.z, "cool nights")
	check(light(45,6.0).energy < midnight.energy, "night intensity varies with the lunar cycle")
	check(light(45,0.5,180).twilight.w == 1.0, "the other side of the band is in darkness")
	var dawn = light(35,0.25)
	var dusk = light(35,0.75)
	check(dawn.twilight.z > dusk.twilight.z and dusk.twilight.x > dawn.twilight.x, "pale dawn and amber dusk")
	check(light(45,72.5).sky.z > light(45,24.5).sky.z, "northern winter sky")
	check(light(-45,24.5).sky.z > light(-45,72.5).sky.z, "southern seasons are reversed")
	check(light(80,24.0).twilight.w == 0.0 and light(80,72.5).twilight.w == 1.0, "polar day and night")
	check(light(4,0.0).sky != light(80,0.0).sky, "latitude changes the colour of night")

	# At the horizon the sun and moon exchange directions only in the dark.
	# Check irradiance, not the unlit direction, over an accelerated day.
	var peak_jump = 0.0
	for latitude in [-78, -42, 0, 18, 45, 73]:
		var previous = light(latitude,0.0)
		for minute in range(1,1441):
			var now = light(latitude,minute / 1440.0)
			var ray: Vector3 = now.direction
			check(ray.is_normalized() and ray.y >= -0.00001, "a caster always points above ground")
			check(now.sky.is_finite() and now.twilight.is_finite(), "finite ambient light")
			var jump: float = (previous.direction * previous.energy).distance_to(ray * now.energy)
			peak_jump = maxf(peak_jump,jump)
			check(absf(now.twilight.w - previous.twilight.w) < 0.03, "gradual night lighting")
			previous = now
	check(peak_jump < 0.08, "no visible flip in the directional light at sunrise or sunset")
	print("SEASONAL_LIGHT_RESULT: ", "PASS" if failures == 0 else "FAIL", " peak_minute_delta=", peak_jump)
	quit(0 if failures == 0 else 1)
