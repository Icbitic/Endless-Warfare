extends SceneTree

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		push_error("SKY: " + reason)

func _key(code: Key) -> void:
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		Input.parse_input_event(key)
		Input.flush_buffered_events()

func _run() -> void:
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	current_scene = game
	var menu = game.get_node("SkyMenu")
	var renderer: WorldRenderer = game.map.renderer
	var env: WorldClimateController = renderer.environment
	var world := WorldData.new(64)
	world.pages = RegionFixture.new(99)
	world.pages.network = game.session.network
	world.generation_info.start = [32,32]
	game.session.world = world
	game.session.world_replaced.emit(world)
	game.session.set_physics_process(false)
	game.map.set_process(false)
	game.camera.set_process(false)
	await process_frame
	_key(KEY_L)
	check(not menu.visible, "no preview on a map without solar lighting")
	world.climate_enabled = true
	world.climate_offset = WorldGeography.cell_at(90.0, 78.0) - renderer.view_center_cell()
	var revision := world.revision
	env.fixed_days = 24.25
	renderer.set_weather("light_rain",0.0,0.63)
	var original: Dictionary = renderer.weather.values.duplicate()
	_key(KEY_L)
	check(menu.visible and game.camera.input_enabled, "preview opens with camera navigation")
	check(menu._clock.text == "12:00" and menu._seasons[1].button_pressed, "time is local to longitude")
	_key(KEY_M)
	check(not game.get_node("SoundMenu").visible, "one panel at a time")
	var before: Color = menu._sky.gradient.get_color(0)
	menu._seasons[3].pressed.emit()
	check(env.fixed_days == 76.25 and menu._clock.text == "12:00", "season preserves local time")
	check(before != menu._sky.gradient.get_color(0), "polar night changes the sun strip")
	world.climate_offset.y = WorldGeography.cell_at(90.0, -78.0).y - renderer.view_center_cell().y
	menu._process(0.0)
	check(menu._seasons[1].button_pressed, "opposite hemisphere changes the season name")
	menu._modes.snowy.pressed.emit()
	check(renderer.weather.mode == "snowy" and not env.automatic_weather, "manual weather")
	menu._play.pressed.emit()
	menu._process(0.1)
	check(env.fixed_days > 76.25, "time lapse advances")
	menu._time.value = 5
	check(not menu._playing and menu._clock.text == "00:05", "scrub pauses and crosses midnight")
	var previous: Vector2 = game.camera.position
	var previous_zoom: Vector2 = game.camera.zoom
	menu._village.set_pressed_no_signal(true)
	menu._village.pressed.emit()
	var deadline := Time.get_ticks_msec()+8000
	while renderer.world == world and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.world != world and game.session.world == world, "a local visit keeps the session world")
	check(menu.visible and menu._clock.text == "22:00" and not env.automatic_weather and renderer.weather.mode == "clear", "visit starts with the lamps on")
	# The settlement can move and turn as the coastline changes. The inn
	# has a clear five-cell span across its narrowest interior dimension.
	var inn := renderer.view_center_cell()
	check(menu._visit.current == menu._visit.MILL_COURT, "the first stop is Mill Court")
	var on_floor := true
	for y in range(inn.y - 2, inn.y + 3):
		for x in range(inn.x - 2, inn.x + 3):
			on_floor = on_floor and renderer.world.has_cell(x, y, WorldTypes.Layer.FLOOR)
	check(on_floor, "camera frames the inn floor")
	check(game.map.set_cell(5,5,WorldTypes.Tile.LAND) == ERR_UNCONFIGURED, "visits cannot send construction")
	check(menu._places.visible and menu._stops.size() == menu._visit.PLACES.size() and menu._stops.size() == 10, "the local camera can compare all latitudes")
	menu._seek(8 * 60 + 17)
	menu._choose_weather("rain")
	game.camera.teleport_to_cell(Vector2i(111,126))
	_key(KEY_HOME)
	check(game.camera.focus_cell() == inn, "Home returns to the inn during the visit")
	var previous_island = renderer.world
	# A cancelled choice must not interrupt a later one or replace the real
	# camera saved on arrival at the inn.
	menu._stops[0].pressed.emit()
	menu._stops[3].pressed.emit()
	for index in [4,0,1,3,9,5,6,7,8,2]:
		menu._stops[index].pressed.emit()
		deadline = Time.get_ticks_msec()+6000
		while menu._visit.current != index and Time.get_ticks_msec() < deadline: await process_frame
		var destination: Dictionary = menu._visit.PLACES[index]
		check(renderer.world != previous_island and renderer.world != world and game.session.world == world, "only the local renderer visits " + destination.name)
		check(menu._visit.current == index and menu._stops[index].button_pressed and game.camera.home_cell == renderer.view_center_cell(), "selection and framing at " + destination.name)
		var lat := WorldGeography.latitude(menu._cell().y)
		check(WorldClimate.region_at(lat) == WorldClimate.region_at(destination.latitude), "actual regional climate at " + destination.name)
		check(menu._clock.text == "08:17" and renderer.weather.mode == "rain", "light comparison preserves the local hour and weather")
		check(game.map.set_cell(2,3,WorldTypes.Tile.LAND) == ERR_UNCONFIGURED, "all regional visits remain read-only")
		previous_island = renderer.world
	# Also return during a transfer. The hidden panel cannot reopen later.
	menu._stops[0].pressed.emit()
	menu._village.set_pressed_no_signal(false)
	menu._village.pressed.emit()
	check(not menu._places.visible and renderer.world == world and game.camera.position == previous and game.camera.zoom == previous_zoom, "island restores the camera")
	check(renderer.weather.mode == "snowy" and menu._clock.text == "00:05", "island restores the sky")
	menu._village.set_pressed_no_signal(true)
	menu._village.pressed.emit()
	_key(KEY_ESCAPE)
	check(not menu.visible and env.fixed_days == 24.25 and not env.automatic_weather, "restores previous time")
	check(renderer.weather.values == original and renderer.weather_preset == "light_rain", "preserves custom weather amount")
	env.fixed_days = -1.0
	renderer.set_automatic_weather()
	_key(KEY_L)
	menu._modes.foggy.pressed.emit()
	_key(KEY_L)
	check(not menu.visible and env.fixed_days < 0.0 and env.automatic_weather, "returns to the shared clock")
	check(world.revision == revision, "preview does not write to the world")
	_key(KEY_L)
	game.session.world_replaced.emit(world)
	check(not menu.visible and env.fixed_days < 0.0, "travel exits preview")
	deadline = Time.get_ticks_msec()+8000
	# Leave while a job is outstanding, then reopen without visiting.
	_key(KEY_L)
	while menu._visit._task >= 0 and Time.get_ticks_msec() < deadline: await process_frame
	check(game.session.world == renderer.world and menu.visible and menu._visit._task < 0, "cancelled visits cannot reopen the village")
	_key(KEY_ESCAPE)
	game.queue_free()
	await process_frame
	print("SKY_MENU_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
