extends SceneTree

const Listener = preload("res://game_world/audio/island_listener.gd")
const Art = preload("res://core/world/settlement_art.gd")
const T = WorldTypes.Tile
const L = WorldTypes.Layer
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		push_error("AUDIO: " + reason)

func _listen() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	var spot := Vector2i(-1, -1)
	var near := Listener.surroundings(world, spot)
	check(near.sea == 0.0 and world.chunks.is_empty(), "unloaded tiles are silent and stay unloaded")
	var chunk := WorldChunkData.new()
	chunk.terrain.fill(T.LAND)
	world.install_chunk(-Vector2i.ONE, chunk)
	world.set_cell(-1, -1, L.PLANT, T.TREE)
	world.set_cell(-2, -1, L.ROOF, T.ROOF_RAFTER_NS)
	near = Listener.surroundings(world, spot)
	check(near.sea == 0.0 and near.leaves > 0.0 and near.roof == 0.0, "isolated tree, open rafters and dry chunk edge")
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var cell := Vector2i(-5, -5) + offset
		world.set_cell(cell.x, cell.y, L.ROOF, T.ROOF_PANEL)
	var indoors := Listener.surroundings(world, Vector2i(-5,-5))
	check(indoors.roof == 1.0, "intact roof shelters the listener")
	var index := 27 * WorldTypes.CHUNK_SIZE + 27
	chunk.set_cell(Vector2i(27, 27),L.FLOOR,T.CLEAN_FLOOR)
	chunk.decorate(index, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.COLD_STOVE)
	indoors = Listener.surroundings(world, Vector2i(-5,-5))
	check(indoors.hearth == 0.0 and indoors.site == Listener.Site.RUIN, "a cold stove marks a ruin and stays silent")
	chunk.decorate(index, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.STOVE)
	indoors = Listener.surroundings(world, Vector2i(-5,-5))
	check(indoors.site == Listener.Site.VILLAGE, "the same room with a lit stove belongs to a village")
	check(indoors.hearth == 1.0 and Listener.surroundings(world,spot).hearth < 0.1, "raised fire recedes beyond a roof")
	check(Listener.surroundings(world, Vector2i(-17,-5)).hearth == 0.0, "other streets are quiet")
	var water := WorldChunkData.new()
	water.terrain.fill(T.WATER)
	world.install_chunk(Vector2i(0,-1), water)
	var rain: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS.rain
	var coast := Listener.surroundings(world, spot)
	check(coast.balance.wash > 0.0 and coast.balance.pond == 0.0, "surf comes from the loaded shore on the right")
	check(absf(Listener.surroundings(world, Vector2i(15,-15)).balance.wash) < 0.0001, "open water has no preferred direction")
	var shore := Listener.gains(coast, rain, 0.0, 0.0)
	var shelter := Listener.gains(indoors, rain, 0.0, 0.0)
	check(shelter.rain > 0.0 and shelter.rain < shore.rain and shelter.wind < shore.wind, "roof attenuates weather")
	check(shore.eaves == 0.0 and shelter.eaves > shelter.rain, "rain moves onto the shingles under cover")
	check(Listener.gains(indoors, rain, 0.0, 1.0).hearth == 0.0, "fires fade before the map")
	check(shore.leaves > 0.0 and shore.wash > 0.5, "wind in trees and waves meet at shoreline")
	check(Listener.gains(coast,rain,1.0,0.0).wash == 0.0, "continuous ice stops the surf")
	water.water_bodies.resize(water.terrain.size())
	water.water_bodies.fill(WorldTypes.WaterBody.POND)
	var shallows := Listener.surroundings(world,spot)
	check(shallows.balance.pond == coast.balance.wash and shallows.balance.wash == 0.0, "pond and surf take turns without panning each other")
	var pond := Listener.gains(shallows,rain,0.0,0.0)
	check(pond.wash == 0 and pond.pond > 0.0 and pond.pond < shore.wash, "pond has a separate softer voice")
	var frozen := rain.duplicate()
	frozen.ice = 1.0
	frozen.snow_cover = 1.0
	var winter := Listener.gains(Listener.surroundings(world,spot),frozen,1.0,0.0)
	check(winter.pond == 0.0 and winter.meadow == 0.0, "ice and snow quiet the shallows and grass")
	check(Listener.gains(near, rain, 0.0, 0.0).meadow > 0.0, "meadow wind at sparse groves")
	var far := Listener.gains(coast,rain,0.0,1.0)
	check(far.wash == 0.0 and far.pond == 0.0 and far.meadow == 0.0 and far.leaves == 0.0 and far.rain == 0.0 and far.wind > 0.0, "only air carries to the atlas")

func _springs() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	for x in [-1, 0]:
		var piece := WorldChunkData.new()
		piece.terrain.fill(T.LAND)
		world.install_chunk(Vector2i(x, 0), piece)
	var bank: WorldChunkData = world.chunks[Vector2i.LEFT]
	var lake: WorldChunkData = world.chunks[Vector2i.ZERO]
	lake.terrain.fill(T.WATER)
	lake.water_bodies.resize(lake.terrain.size())
	lake.water_bodies.fill(WorldTypes.WaterBody.POND)
	var clear: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS.clear
	var eye := Vector2i(-2, 10)
	var index := (eye.y - 1) * WorldTypes.CHUNK_SIZE + eye.x + WorldTypes.CHUNK_SIZE
	var still := Listener.gains(Listener.surroundings(world, eye), clear, 0.0, 0.0)
	check(still.spring == 0.0 and still.pond > 0.0, "a plain pond carries no trickle")
	for kind in ["wellspring", "travertine"]:
		bank.decorate(index, Art.Finish.NONE, Art.exterior_id(kind))
		var near := Listener.surroundings(world, eye)
		var edge := Listener.surroundings(world, eye + Vector2i.RIGHT * 2)
		check(near.spring == 1.0 and edge.spring < near.spring and edge.spring > 0.0, "source follows the pool below " + kind)
		check(edge.balance.spring < 0.0 and edge.balance.pond > 0.0, "spring and pond pan separately across a chunk boundary")
		var running := Listener.gains(near, clear, 1.0, 0.0)
		check(running.spring > 0.0 and running.pond < still.pond, "open spring comes forward even with sea ice")
		var frost := clear.duplicate()
		frost.ice = 0.3
		check(Listener.gains(near, frost, 0.0, 0.0).spring == 0.0, "an iced-over spring stops flowing")
		check(Listener.gains(near, clear, 0.0, 1.0).spring == 0.0, "spring fades before the map")
		check(Listener.surroundings(world, eye + Vector2i.LEFT * Listener.SPRING_RADIUS).spring == 0.0, "trickle stays near its source")
	bank.decorate(index, Art.Finish.NONE, Art.exterior_id("mudpot"))
	check(Listener.surroundings(world, eye).spring == 0.0, "a steam vent is not a water source")
	check(world.chunks.size() == 2, "no terrain requested by spring panning")

func _camps() -> void:
	var camps = JSON.parse_string(FileAccess.get_file_as_string("res://crates/terrain/data/sites.json"))
	const Weather = preload("res://game_world/rendering/world_weather.gd").PRESETS
	const SIDE = WorldTypes.CHUNK_SIZE
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	for x in [-1, 0]:
		var chunk := WorldChunkData.new()
		chunk.terrain.fill(T.LAND)
		world.install_chunk(Vector2i(x, 0), chunk)
	var west: WorldChunkData = world.chunks[Vector2i.LEFT]
	var east: WorldChunkData = world.chunks[Vector2i.ZERO]
	for name in ["chart_camp","signal_camp","field_press","cutters_camp","tide_camp","shade_camp","ice_camp","pilgrim_camp"]:
		west.settlement.clear()
		east.settlement.clear()
		var plan = camps[name].variants[0]
		var width = int(plan.size[0])
		for cell in plan.cells:
			if cell[2] <= Art.YARD: continue
			var p = Vector2i(int(cell[0]) % width - 7,int(cell[0])/width)
			var piece: WorldChunkData = world.chunks[WorldData.chunk_at(p)]
			piece.decorate(p.y * SIDE + posmod(p.x,SIDE),Art.Finish.NONE,int(cell[2]))
		var place := Listener.surroundings(world, Vector2i(0, 6))
		check(place.site == Listener.Site.CAMP and place.hearth == 0.0, name + " has its own music and a cold fire ring")
		check((place.canvas > 0.0) == (name != "shade_camp"), "only canvas tents drum in rain at " + name)
	# The marker and tent in the last camp straddle the western chunk boundary.
	var pole := Vector2i(-3, 6)
	var near := Listener.surroundings(world, pole)
	var side := Listener.surroundings(world, Vector2i(0, 6))
	var far := Listener.surroundings(world, Vector2i(3, 6))
	check(near.canvas == 1.0 and side.canvas < near.canvas and far.canvas == 0.0, "rain on the fly recedes over six cells")
	check(side.balance.canvas < 0.0 and near.balance.canvas == 0.0, "the tent stays to the west across a seam")
	var rain := Listener.gains(near, Weather.rain, 0.0, 0.0)
	check(rain.canvas > 0.0 and rain.rain < Listener.gains(far, Weather.rain, 0.0, 0.0).rain, "canvas takes over part of the outdoor rain")
	check(Listener.gains(near, Weather.clear, 0.0, 0.0).canvas == 0.0 and Listener.gains(near, Weather.snowy, 0.0, 0.0).canvas == 0.0, "canvas is quiet outside rain")
	check(Listener.gains(near, Weather.rain, 0.0, 1.0).canvas == 0.0, "tent rain cannot reach the atlas")
	world.set_cell(-1,6,L.WALL,T.WALL)
	check(Listener.surroundings(world, Vector2i(0,6)).canvas == side.canvas * 0.25, "walls muffle the tent")
	world.set_cell(pole.x,pole.y,L.FLOOR,T.CLEAN_FLOOR)
	var remnant := Listener.surroundings(world, Vector2i(0,6))
	check(remnant.site == Listener.Site.RUIN and remnant.canvas == 0.0, "after striking camp the stele stands alone")
	check(world.chunks.size() == 2, "camp ambience never requests terrain")

func _hearth_rooms() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	for key in [Vector2i.LEFT, Vector2i.ZERO]:
		var piece := WorldChunkData.new()
		piece.terrain.fill(T.LAND)
		world.install_chunk(key, piece)
	var center := Vector2i(1, 3)
	for x in range(-1,3):
		for y in range(2,5):
			world.set_cell(x,y,L.ROOF,T.ROOF_PANEL)
			world.set_cell(x,y,L.FLOOR,T.CLEAN_FLOOR)
	var source: WorldChunkData = world.chunks[Vector2i.LEFT]
	source.decorate(4 * WorldTypes.CHUNK_SIZE - 1, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.STOVE)
	var through := func() -> float: return Listener.surroundings(world,center).hearth
	var open: float = through.call()
	var left: float = Listener.surroundings(world,center).balance.hearth
	var right: float = Listener.surroundings(world,center + Vector2i.LEFT * 4).balance.hearth
	check(left < 0 and right == -left and absf(left) < 0.3, "crossing a fire changes its direction gently")
	var twin := 3 * WorldTypes.CHUNK_SIZE + 3
	world.set_cell(3,3,L.FLOOR,T.CLEAN_FLOOR)
	var room: WorldChunkData = world.chunks[Vector2i.ZERO]
	room.decorate(twin, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.STOVE)
	var pair := Listener.surroundings(world,center)
	check(pair.balance.hearth == 0.0 and pair.hearth == open, "two equally audible stoves balance without doubling the level")
	world.set_cell(0,3,L.WALL,T.WALL)
	check(Listener.surroundings(world,center).balance.hearth > 0.0, "the clearer fire draws sound to its side")
	room.decorate(twin, Art.Finish.TIMBER, 0)
	world.set_cell(3,3,L.FLOOR,-1)
	var wall: float = through.call()
	world.set_cell(0,3,L.WALL,-1)
	var crossing: WorldChunkData = world.chunks[Vector2i.ZERO]
	for part in [Art.Part.SIDE_DOOR, Art.Part.DOOR]:
		crossing.decorate(3 * WorldTypes.CHUNK_SIZE,Art.Finish.TIMBER,Art.INTERIOR+part)
		var door: float = through.call()
		check(open > 0.7 and open > door and door > wall and wall > 0.0, "walls muffle the hearth more than a door")
	# A gap to either side of a post stays audible. Two touching corners
	# are a continuous barrier, even at a diagonal across a chunk seam.
	crossing.decorate(3 * WorldTypes.CHUNK_SIZE,Art.Finish.TIMBER,0)
	var diagonal := Vector2i(0,4)
	var across: float = Listener.surroundings(world,diagonal).hearth
	world.set_cell(0,3,L.WALL,T.WALL)
	check(Listener.surroundings(world,diagonal).hearth == across, "sound passes the open side of a post")
	world.set_cell(-1,4,L.WALL,T.WALL)
	check(Listener.surroundings(world,diagonal).hearth < across, "a sealed diagonal muffles the fire")
	check(world.chunks.size() == 2, "hearing across a chunk edge requests no extra terrain")

func _key(code: Key) -> void:
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		Input.parse_input_event(key)
		Input.flush_buffered_events()

func _run() -> void:
	_listen()
	_springs()
	_camps()
	_hearth_rooms()
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	var audio = game.get_node("Sound")
	var menu = game.get_node("SoundMenu")
	var path := "user://audio-test-%s.cfg" % OS.get_process_id()
	audio.preferences_path = path
	root.add_child(game)
	current_scene = game
	audio.bind(game.map.renderer, game.session)
	if DisplayServer.get_name() == "headless":
		check(not audio._focused and audio._level("Music") == 0.0, "no decoder starts for a windowless client")
	audio._focused = true
	var world := WorldData.new(64)
	world.generation_info.start = [32,32]
	for i in 4:
		var chunk := WorldChunkData.new()
		chunk.terrain.fill(T.LAND)
		world.install_chunk(Vector2i(i % 2, i >> 1), chunk)
	game.session.world = world
	game.session.world_replaced.emit(world)
	game.session.set_physics_process(false)
	game.map.set_process(false)
	game.camera.set_process(false)
	game.map.renderer.set_weather("rain",0.0)
	check(audio._music.bus == &"Master" and audio._beds.rain.bus == &"Master", "music and weather keep their stereo image")
	for key in ["wash", "pond", "hearth", "spring", "canvas"]:
		check(audio._beds[key].bus == StringName(key) and audio._panners.has(key), "local sound bus for " + key)
	audio._gap = 0
	await process_frame
	await process_frame
	for stream in audio.PLACE.values():
		check(stream.loop and stream.get_length() > 15, "ambience loops")
	for stream in audio.MUSIC.values():
		check(not stream.loop and stream.get_length() > 60, "instrumental has a natural end")
	for stream in audio.TOUCH.values():
		check(stream.get_length() < 1.0, "short one-shot")
	check(audio.now_playing == "Blue Eaves" and audio._beds.rain.playing, "daytime rain opens with the rain score and the outdoor recording")
	var initial = audio._music.get_stream_playback()
	game.map.renderer.set_weather("snowy",0.0)
	game.camera.teleport_to_cell(Vector2i(25,30))
	audio._process(0.2)
	check(audio._music.get_stream_playback() == initial, "weather and travel leave the current performance alone")
	check(audio._opening_track() == "First Frost", "new snow favours the winter theme")
	game.map.renderer.overview_weight = 1.0
	audio._sample()
	check(audio._next_song() == "Lines of Latitude", "the world map has a theme of its own")
	check(audio._targets.keys() == ["wind"] and audio._music.get_stream_playback() == initial,
			"pulling back leaves only the wind and the current performance")
	game.map.renderer.overview_weight = 0.0
	audio._sample()
	check(audio._opening_track() == "First Frost", "landing again restores the local weather choice")
	initial = null
	game.map.renderer.set_weather("light_rain",0.0)
	check(audio._opening_track() == "Blue Eaves", "drizzle shares the rain theme")
	game.map.renderer.set_weather("clear",0.0)
	check(audio._opening_track() == "Fernlight", "inland daylight returns to the forest theme")
	var remaining: Array = audio._playlist
	audio._playlist = ["Windowglow", "Where the Pines End"]
	check(audio._next_song() == "Where the Pines End", "leave the night piece for after sunset if possible")
	audio._playlist = ["Windowglow"]
	check(audio._next_song() == "Windowglow", "finish a complete set even in daylight")
	audio._playlist = remaining
	# Reuse one cell beside the listener to compare a closed house with its ruins.
	var room: WorldChunkData = world.chunks[Vector2i.ZERO]
	var doorway := Vector2i(31, 30)
	var at := doorway.y * WorldTypes.CHUNK_SIZE + doorway.x
	room.set_cell(doorway, L.FLOOR, T.CLEAN_FLOOR)
	for part in [Art.Part.DOOR, Art.Part.SIDE_DOOR]:
		room.decorate(at, Art.Finish.TIMBER, Art.INTERIOR + part)
		audio._nearby = Listener.surroundings(world, Vector2i(32, 30))
		check(audio._opening_track() == "Open Shutters", "doors across a chunk seam identify an inhabited street")
	for part in [Art.Part.JAMB, Art.Part.SIDE_JAMB, Art.Part.RUINED]:
		room.decorate(at, Art.Finish.TIMBER, Art.INTERIOR + part)
		audio._nearby = Listener.surroundings(world, Vector2i(32, 30))
		check(audio._opening_track() == "Clover in the Courtyard", "an abandoned room has its own daytime theme")
	room.decorate(at, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.CHEST)
	check(Listener.surroundings(world, doorway).site == Listener.Site.OPEN, "storage alone is ambiguous")
	room.decorate(at, Art.Finish.TIMBER, Art.exterior_id("debris"))
	check(Listener.surroundings(world, doorway).site == Listener.Site.RUIN, "fallen masonry on a surviving floor")
	room.set_cell(doorway, L.FLOOR, -1)
	check(Listener.surroundings(world, doorway).site == Listener.Site.OPEN, "clearing the floor removes its debris")
	room.decorate(at, Art.Finish.NONE, Art.exterior_id("arch"))
	audio._nearby = Listener.surroundings(world, Vector2i(32, 30))
	check(audio._next_song() == "Clover in the Courtyard", "outdoor ruins use the same theme")
	check(Listener.surroundings(world, Vector2i(42,30)).site == Listener.Site.OPEN, "a distant arch leaves the local score alone")
	room.decorate(at, Art.Finish.NONE, Art.exterior_id("trail-tent"))
	audio._nearby = Listener.surroundings(world, Vector2i(32, 30))
	check(audio._next_song() == "Folded Maps", "daylight at camp favours Folded Maps")
	check(audio.now_playing == "Blue Eaves", "changing sites never interrupts a song")
	game.map.renderer.environment.report = {"solar":{"energy":1.0, "elevation":11.0}}
	check(audio._opening_track() == "Where the Pines End", "a low sun favours the guitar and piano")
	game.map.renderer.set_weather("rain",0.0)
	check(audio._opening_track() == "Blue Eaves", "a wet evening keeps its rain music until nightfall")
	game.map.renderer.set_weather("clear",0.0)
	game.map.renderer.environment.report = {"solar":{"energy":0.05, "elevation":-3.0}}
	check(audio._opening_track() == "Windowglow", "night theme when sun is down")
	audio._playlist = ["Blue Eaves", "Tidepath", "Windowglow"]
	check(audio._next_song() == "Windowglow", "night claims its theme when available")
	audio._playlist.erase("Windowglow")
	check(audio._next_song() == "Tidepath", "do not immediately repeat the previous song across sets")
	audio._playlist = remaining
	game.map.renderer.set_weather("rain",0.0)
	check(audio._opening_track() == "Windowglow", "night keeps its theme through rain")
	game.map.renderer.set_weather("clear",0.0)
	game.map.renderer.environment.report = {}
	var played := [audio.now_playing]
	audio._music.stop()
	audio._finished()
	var rest: float = audio._gap
	menu._sync()
	check(menu._track.text == "Between songs", "the mixer explains the quiet interval")
	check(rest >= 48.0 and rest <= 96.0 and audio.now_playing.is_empty(), "leave room for the island between songs")
	audio._focused = false
	audio._process(5.0)
	check(is_equal_approx(audio._gap, rest), "a background window keeps its place in the silence")
	audio._focused = true
	audio._process(8.0)
	check(audio.now_playing.is_empty() and is_equal_approx(audio._gap, rest - 8.0), "the gap uses listening time")
	var bed: int = audio.levels.Ambience
	audio.levels.Ambience = 0
	audio._process(1.0)
	check(is_equal_approx(audio._gap, rest - 12.0), "shorter pause with ambience turned off")
	audio.levels.Ambience = bed
	for count in audio.MUSIC.size() - 1:
		audio._start_song()
		check(audio.now_playing not in played, "play a full set before repeating")
		played.append(audio.now_playing)
	audio._start_song()
	check(audio.now_playing != played.back(), "no immediate repeat across sets")
	game.session.command_finished.emit("0", {"ok":false})
	check(not audio._effects.place.playing, "rejected action silent")
	game.session.command_finished.emit("1", {"ok":true})
	check(audio._effects.place.playing, "successful action sounds once")
	_key(KEY_M)
	check(menu.visible and not game.camera.input_enabled, "M opens the mixer and locks navigation")
	check(menu._track.text == audio.now_playing, "the mixer follows the score")
	var previous: int = audio.levels.Music
	_key(KEY_RIGHT)
	check(audio.levels.Music == previous + 1, "slider responds to keyboard")
	menu._mute.pressed.emit()
	audio._process(1.0)
	check(menu._track.text == "Muted", "mute takes priority over the current title")
	check(audio.muted and audio._music.stream_paused and not audio._beds.wind.playing, "mute pauses music and releases ambience")
	_key(KEY_ESCAPE)
	check(not menu.visible and game.camera.input_enabled, "Escape returns control")
	audio.levels.Music = 0
	audio.muted = false
	menu._sync()
	check(menu._track.text == "Music off", "music can be off while the island still plays")
	audio.read_preferences()
	check(audio.levels.Music == previous + 1 and audio.muted, "audio preferences reload separately")
	audio.muted = false
	audio._process(0.1)
	check(audio._music.playing and not audio._music.stream_paused, "resume paused music")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await audio.shutdown()
	game.queue_free()
	await process_frame
	print("AUDIO_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
