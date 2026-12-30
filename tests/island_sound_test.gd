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
	for x in range(6): world.set_cell(x,-1,L.PATH,T.BRIDGE)
	var pier := Listener.surroundings(world,spot)
	var in_wind := Listener.gains(pier,rain,0.0,0.0)
	check(in_wind.timber > 0 and in_wind.timber < 0.1 and in_wind.wash == shore.wash, "the pier creaks quietly above the surf")
	check(pier.balance.timber > 0 and Listener.surroundings(world,Vector2i(6,-1)).balance.timber < 0, "timber pans across the pier and chunk edge")
	check(Listener.gains(pier,rain,0,0,0).timber == 0 and Listener.gains(pier,rain,0,1).timber == 0, "the pier falls silent in calm air and on the chart")
	for x in range(6): world.set_cell(x,-1,L.PATH,-1)
	check(Listener.surroundings(world,spot).local.timber == 0, "removing the planks restores the original soundscape")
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

func _gardens() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	var piece := WorldChunkData.new()
	piece.terrain.fill(T.LAND)
	world.install_chunk(Vector2i.ZERO, piece)
	for x in range(10, 23, 3):
		for y in range(10, 23, 3):
			piece.set_cell(Vector2i(x, y), L.FLOOR, T.TILLED_SOIL)
			piece.decorate(y * WorldTypes.CHUNK_SIZE + x, Art.Finish.NONE, Art.exterior_id("taro"))
	var plot := Listener.surroundings(world, Vector2i(16, 16))
	var breeze: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS.clear.duplicate()
	breeze.wind = 0.9
	var dry := Listener.gains(plot, breeze, 0, 0, 1, {"moisture": 0.2, "temperature_now": 18.0})
	var wet := Listener.gains(plot, breeze, 0, 0, 1, {"moisture": 0.9, "temperature_now": 18.0})
	var cold := Listener.gains(plot, breeze, 0, 0, 1, {"moisture": 0.2, "temperature_now": -3.0})
	check(plot.site == Listener.Site.ORCHARD and plot.crops > 0, "market gardens register as planted ground")
	check(dry.meadow > wet.meadow and wet.meadow > cold.meadow, "damp or frozen beds rustle less")

func _rain() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	var piece := WorldChunkData.new()
	piece.terrain.fill(T.LAND)
	world.install_chunk(Vector2i.ZERO, piece)
	var presets: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS
	var place := Vector2i(31, 10)
	piece.decorate(10 * WorldTypes.CHUNK_SIZE + 31, Art.Finish.NONE, Art.exterior_id("sluice"))
	check(Listener.surroundings(world,place).local.sluice == 0 and world.chunks.size() == 1, "missing neighbors do not supply water")
	for x in range(24,31):
		for y in range(5,15):
			piece.set_cell(Vector2i(x, y), L.PLANT, T.TREE)
	var grove := Listener.surroundings(world, place)
	var dry := Listener.gains(grove, presets.rain, 0, 0, 1, {"moisture":0.22})
	var wet := Listener.gains(grove, presets.rain, 0, 0, 1, {"moisture":0.97})
	check(dry.runoff > 0 and wet.runoff > dry.runoff and wet.rain < dry.rain, "a humid canopy changes the rain mix")
	var melt: Dictionary = presets.clear.duplicate()
	melt.snow_cover = 0.74
	check(Listener.gains(grove, melt, 0, 0, 1, {"temperature_now":-1.0}).runoff == 0, "frozen branches stay quiet")
	check(Listener.gains(grove, melt, 0, 0, 1, {"temperature_now":3.0}).runoff > 0, "spring thaw without rainfall")
	for x in range(24,31):
		for y in range(5,15):
			piece.set_cell(Vector2i(x, y), L.PLANT, -1)
			piece.set_cell(Vector2i(x, y), L.PATH, T.STONE_ROAD)
	var court := Listener.surroundings(world, place)
	var paving := Listener.gains(court, presets.rain, 0, 0)
	check(paving.paving > 0 and paving.runoff == 0 and wet.paving == 0, "paved courts sound different")
	check(Listener.gains(court, presets.clear, 0, 0).paving == 0 and Listener.gains(court, presets.rain, 0, 1).paving == 0, "no paving on clear day or chart")

func _courtyards() -> void:
	var world := WorldData.new(0)
	world.generation_info.streaming = {}
	for key in [Vector2i.LEFT, Vector2i.ZERO]:
		var chunk := WorldChunkData.new()
		chunk.terrain.fill(T.LAND)
		world.install_chunk(key, chunk)
	var rain: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS.rain
	var place := Vector2i(1, 12)
	var street := Listener.surroundings(world, place)
	for y in range(8, 16):
		world.set_cell(-1, y, L.WALL, T.WALL)
		world.set_cell(-1, y, L.ROOF, T.ROOF_PANEL)
	var court := Listener.surroundings(world, place)
	var upwind := Listener.surroundings(world, Vector2i(-3, 12))
	var outside := Listener.gains(street, rain, 0, 0)
	var sheltered := Listener.gains(court, rain, 0, 0)
	check(court.lee > 0.5 and upwind.lee == 0.0, "only the downwind side of a wall shelters a court")
	check(court.roof == 0 and sheltered.wind < outside.wind and sheltered.wind > 0, "wind subsides on the sheltered side across a chunk edge")
	check(sheltered.runoff > outside.runoff and sheltered.rain < outside.rain and sheltered.eaves == 0, "hear drips beside a roof without being inside")
	check(Listener.gains(court, rain, 0, 1) == Listener.gains(street, rain, 0, 1), "local shelter leaves the chart wind unchanged")
	world.set_cell(-1, 11, L.WALL, -1)
	var gap := Listener.surroundings(world, place)
	check(gap.lee > 0 and gap.lee < court.lee, "an open passage admits part of the wind")
	for y in range(8, 16):
		world.set_cell(-1, y, L.ROOF, -1)
	var broken := Listener.surroundings(world, place)
	check(broken.lee == gap.lee and broken.eave == 0, "a roofless ruin breaks wind without runoff")
	check(world.chunks.size() == 2, "wind and eaves never load surrounding terrain")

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
	_gardens()
	_rain()
	_courtyards()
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
	for key in ["wash", "pond", "hearth", "spring", "canvas"] + Listener.LOCAL_SOUNDS:
		check(audio._beds[key].bus == StringName(key) and audio._panners.has(key), "local sound bus for " + key)
	audio._gap = 0
	await process_frame
	await process_frame
	for stream in audio.PLACE.values():
		check(stream.loop and stream.get_length() > 15, "ambience loops")
	var used := {}
	for key in BuiltinContent.REGIONAL_MUSIC:
		check(audio.REGIONAL.has(key), "tradition has a score for " + key)
		used[key] = true
	check(used.size() == audio.REGIONAL.size(), "all regional scores can be heard")
	for song in audio.REGIONAL.values():
		check(not song.stream.loop and song.stream.get_length() > 60, "regional score ends naturally")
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
	var east: WorldChunkData = world.chunks[Vector2i.RIGHT]
	east.tradition = 1
	var arrived := Listener.surroundings(world, Vector2i(32, 30))
	check(arrived.music == BuiltinContent.REGIONAL_MUSIC[0], "unbuilt land has its archipelago's music")
	room.set_cell(doorway, L.FLOOR, T.CLEAN_FLOOR)
	var guest: int = BuiltinContent.REGIONAL_MUSIC.find("lagoon")
	room.decorate(at, Art.FIRST_REGIONAL + guest, Art.INTERIOR + Art.Part.DOOR)
	var shop := Listener.surroundings(world, Vector2i(32, 30))
	check(shop.music == "lagoon" and shop.site == Listener.Site.VILLAGE, "a trading house across a chunk seam has its own music")
	east.tradition = 0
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
	for name in ["apple-tree", "pear-tree", "sluice", "guardian", "adit", "hot-spring"]:
		room.decorate(at, Art.Finish.NONE, Art.exterior_id(name))
		audio._nearby = Listener.surroundings(world, Vector2i(32, 30))
		var expected := "Orchard Steps" if name in ["apple-tree", "pear-tree", "sluice"] else "Sounding Stone"
		check(audio._next_song() == expected, "local music for " + name)
	for part in [Art.Part.HALL, Art.Part.WORKSHOP, Art.Part.REMAINS]:
		room.set_cell(doorway, L.FLOOR, T.CLEAN_FLOOR)
		room.decorate(at, Art.FIRST_REGIONAL, Art.INTERIOR + part)
		var site := Listener.Site.RUIN if part == Art.Part.REMAINS else Listener.Site.VILLAGE
		check(Listener.surroundings(world, Vector2i(32, 30)).site == site, "public building and its remains")
	room.set_cell(doorway, L.FLOOR, -1)
	for name in Listener.SOURCES:
		var key: String = Listener.SOURCES[name]
		room.decorate(at, Art.Finish.NONE, Art.exterior_id(name))
		if key == "sluice":
			check(Listener.surroundings(world, doorway).local.sluice == 0, "dry waterworks stay silent")
			east.set_cell(Vector2i(0,30), L.TERRAIN, T.WATER)
		var local := Listener.surroundings(world, Vector2i(32, 30))
		var weather: Dictionary = preload("res://game_world/rendering/world_weather.gd").PRESETS.clear.duplicate()
		weather.wind = 0.8
		check(local.balance[key] < 0 and Listener.gains(local, weather, 0.0, 0.0)[key] > 0, "source pans across seam at " + name)
		check(Listener.gains(local, weather, 0.0, 1.0)[key] == 0, "chart mutes " + name)
		check(Listener.surroundings(world, doorway + Vector2i.RIGHT * 11).local[key] == 0, "bounded sound for " + name)
		if key == "sluice":
			weather.ice = 0.30
			check(Listener.gains(local, weather, 0.0, 0.0).sluice == 0, "ice stops the waterworks")
			east.set_cell(Vector2i(0,30), L.TERRAIN, T.LAND)
		if key == "cloth":
			room.set_cell(doorway,L.ROOF,T.ROOF_PANEL)
			check(Listener.surroundings(world, doorway).local.cloth == 0, "sheltered cloth stays quiet")
			room.set_cell(doorway,L.ROOF,-1)
		if key in ["timber", "chime", "cloth"]:
			weather.wind = 0
			check(Listener.gains(local, weather, 0.0, 0.0)[key] == 0, "still air silences " + name)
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
	audio._nearby = shop
	var left: int = audio._playlist.size()
	audio._start_song()
	check(audio.now_playing == "When the Lagoon Rests" and audio._playlist.size() == left, "local score supplements the set")
	var underway = audio._music.get_stream_playback()
	audio._nearby = arrived
	check(audio._music.get_stream_playback() == underway, "crossing into another region does not cut a track")
	audio._start_song()
	check(audio.now_playing == "Painted Rushes", "arriving in a new region changes the next piece")
	audio._nearby = shop
	audio._start_song()
	check(audio.now_playing in audio.MUSIC and audio._playlist.size() == left - 1, "travelling back does not replay a regional score")
	audio._heard.clear()
	game.map.renderer.set_weather("snowy",0.0)
	audio._start_song()
	check(audio.now_playing in audio.MUSIC, "weather can still lead the regional music")
	game.map.renderer.set_weather("clear",0.0)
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
