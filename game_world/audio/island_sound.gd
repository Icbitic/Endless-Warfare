extends Node

# Client only. Neither music choices nor audio preferences use the world RNG.
const Listener = preload("res://game_world/audio/island_listener.gd")
const MUSIC = {
	"Orchard Steps": preload("res://asset/audio/music/orchard_steps.ogg"),
	"Sounding Stone": preload("res://asset/audio/music/sounding_stone.ogg"),
	"Folded Maps": preload("res://asset/audio/music/folded_maps.ogg"),
	"Fernlight": preload("res://asset/audio/music/fernlight.ogg"),
	"Tidepath": preload("res://asset/audio/music/tidepath.ogg"),
	"Blue Eaves": preload("res://asset/audio/music/blue_eaves.ogg"),
	"First Frost": preload("res://asset/audio/music/first_frost.ogg"),
	"Open Shutters": preload("res://asset/audio/music/open_shutters.ogg"),
	"Clover in the Courtyard": preload("res://asset/audio/music/clover_in_the_courtyard.ogg"),
	"Where the Pines End": preload("res://asset/audio/music/where_the_pines_end.ogg"),
	"Lines of Latitude": preload("res://asset/audio/music/lines_of_latitude.ogg"),
	"Windowglow": preload("res://asset/audio/music/windowglow.ogg"),
}
# Listen to the tradition of the current port only. A regional piece
# supplements the ordinary set once per visit through the playlist.
const REGIONAL = {
	"rushes": {"title": "Painted Rushes", "stream": preload("res://asset/audio/music/painted_rushes.ogg")},
	"indigo": {"title": "Indigo Afternoon", "stream": preload("res://asset/audio/music/indigo_afternoon.ogg")},
	"bracken": {"title": "Bracken Under Snow", "stream": preload("res://asset/audio/music/bracken_under_snow.ogg")},
	"lagoon": {"title": "When the Lagoon Rests", "stream": preload("res://asset/audio/music/when_the_lagoon_rests.ogg")},
	"cypress": {"title": "Rain on Cypress", "stream": preload("res://asset/audio/music/rain_on_cypress.ogg")},
	"highland": {"title": "Above the Terraces", "stream": preload("res://asset/audio/music/above_the_terraces.ogg")},
	"lotus": {"title": "Market at Dusk", "stream": preload("res://asset/audio/music/market_at_dusk.ogg")},
	"routes": {"title": "Awnings in the Sun", "stream": preload("res://asset/audio/music/awnings_in_the_sun.ogg")},
	"steppe": {"title": "Under the Felt Sky", "stream": preload("res://asset/audio/music/under_the_felt_sky.ogg")},
	"strings": {"title": "Windows on the Lane", "stream": preload("res://asset/audio/music/windows_on_the_lane.ogg")},
	"forest": {"title": "Seeds in the Shade", "stream": preload("res://asset/audio/music/seeds_in_the_shade.ogg")},
	"valley": {"title": "Road to the Orchard", "stream": preload("res://asset/audio/music/road_to_the_orchard.ogg")},
}
const PLACE = {
	"cloth": preload("res://asset/audio/place/cloth.ogg"),
	"sluice": preload("res://asset/audio/place/sluice.ogg"),
	"paving": preload("res://asset/audio/place/paving.ogg"),
	"runoff": preload("res://asset/audio/place/runoff.ogg"),
	"vent": preload("res://asset/audio/place/vent.ogg"),
	"cavern": preload("res://asset/audio/place/cavern.ogg"),
	"timber": preload("res://asset/audio/place/timber.ogg"),
	"chime": preload("res://asset/audio/place/chime.ogg"),
	"canvas": preload("res://asset/audio/place/canvas.ogg"),
	"eaves": preload("res://asset/audio/place/eaves.ogg"),
	"hearth": preload("res://asset/audio/place/hearth.ogg"),
	"wind": preload("res://asset/audio/place/wind.ogg"),
	"leaves": preload("res://asset/audio/place/leaves.ogg"),
	"meadow": preload("res://asset/audio/place/meadow.ogg"),
	"pond": preload("res://asset/audio/place/pond.ogg"),
	"spring": preload("res://asset/audio/place/spring.ogg"),
	"wash": preload("res://asset/audio/place/wash.ogg"),
	"rain": preload("res://asset/audio/place/rain.ogg"),
}
const TOUCH = {
	"select": preload("res://asset/audio/touch/select.wav"),
	"close": preload("res://asset/audio/touch/close.wav"),
	"tick": preload("res://asset/audio/touch/tick.wav"),
	"place": preload("res://asset/audio/touch/place.wav"),
}

var preferences_path := "user://sound.cfg"
var levels := {"Music": 73, "Ambience": 64, "Effects": 70}
var muted := false
var now_playing := ""
var _renderer: WorldRenderer
var _music := AudioStreamPlayer.new()
var _beds: Dictionary[String, AudioStreamPlayer] = {}
var _effects: Dictionary[String, AudioStreamPlayer] = {}
var _panners: Dictionary[String, AudioEffectPanner] = {}
var _targets: Dictionary = {}
var _nearby := {}
var _listen_at: Vector2i
var _listen_revision := -1
var _world_id := 0
var _playlist: Array = []
var _heard: Dictionary[String, bool] = {}
var _gap := 1.25
var _until_sample := 0.0
var _focused := false
var _last_tick := 0
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	read_preferences()
	_rng.randomize()
	add_child(_music)
	_music.finished.connect(_finished)
	for key in PLACE: _beds[key] = _voice(PLACE[key])
	for key in ["wash", "pond", "hearth", "spring", "canvas"] + Listener.LOCAL_SOUNDS:
		var index := AudioServer.get_bus_index(key)
		_beds[key].bus = key
		_panners[key] = AudioServer.get_bus_effect(index, 0)
		_panners[key].pan = 0.0
	for key in TOUCH: _effects[key] = _voice(TOUCH[key])
	# A headless client has no listener. Its dummy window can still report
	# focus and leave Ogg decoders in flight when the engine exits directly.
	if DisplayServer.get_name() == "headless": return
	_focused = get_window().has_focus()
	get_window().focus_exited.connect(func(): _focused = false)
	get_window().focus_entered.connect(func(): _focused = true)

func bind(renderer: WorldRenderer, session: GameSession) -> void:
	if _renderer == renderer: return
	_renderer = renderer
	session.command_finished.connect(_on_result)

func shutdown() -> void:
	set_process(false)
	_renderer = null
	var active := false
	for voice: AudioStreamPlayer in get_children():
		active = active or voice.playing
		voice.stop()
	if active:
		# stop() is queued. The audio thread needs real mixer cycles, even
		# when the last frame ran long or simulation time is accelerated.
		var period := AudioServer.get_time_to_next_mix() + AudioServer.get_time_since_last_mix()
		var until := Time.get_ticks_msec() + clampi(ceili(period * 3000.0), 75, 200)
		while Time.get_ticks_msec() < until:
			await get_tree().process_frame

func _voice(stream: AudioStream) -> AudioStreamPlayer:
	var voice := AudioStreamPlayer.new()
	voice.stream = stream
	voice.volume_linear = 0.0
	add_child(voice)
	return voice

func read_preferences() -> void:
	var file := ConfigFile.new()
	if not FileAccess.file_exists(preferences_path) or file.load(preferences_path) != OK: return
	var mute = file.get_value("sound", "muted", false)
	muted = mute is bool and mute
	for key in levels:
		var value = file.get_value("sound", key, levels[key])
		if value is int:
			levels[key] = clampi(value, 0, 100)

func save_preferences() -> void:
	var file := ConfigFile.new()
	file.set_value("sound", "muted", muted)
	for key in levels: file.set_value("sound", key, levels[key])
	if file.save(preferences_path) != OK: push_warning("Could not save sound preferences")

func _level(key: String) -> float:
	if muted or not _focused: return 0.0
	return pow(levels[key] * 0.01, 1.8)

func _on_result(_id: String, result: Dictionary) -> void:
	if result.get("ok", false): play_effect("place")

func play_effect(key: String) -> void:
	if not _renderer: return
	var volume := _level("Effects")
	if volume == 0.0: return
	if key == "tick":
		var now := Time.get_ticks_msec()
		if now - _last_tick < 105: return
		_last_tick = now
	var voice: AudioStreamPlayer = _effects[key]
	voice.volume_linear = volume
	voice.play()

func _finished() -> void:
	now_playing = ""
	_gap = _rng.randf_range(48.0, 96.0)

func _night() -> bool:
	return _renderer.environment.report.get("solar", {}).get("energy", 1.0) < 0.45

func _opening_track() -> String:
	if _renderer.overview_weight >= 1.0: return "Lines of Latitude"
	var weather: Dictionary = _renderer.weather.values
	if weather.snow_cover >= 0.38 or weather.snow >= 0.3: return "First Frost"
	if _night(): return "Windowglow"
	if weather.rain >= 0.3: return "Blue Eaves"
	if _renderer.environment.report.get("solar", {}).get("elevation", 90.0) < 20.0: return "Where the Pines End"
	match _nearby.get("site", Listener.Site.OPEN):
		Listener.Site.ORCHARD: return "Orchard Steps"
		Listener.Site.STONE: return "Sounding Stone"
		Listener.Site.CAMP: return "Folded Maps"
		Listener.Site.VILLAGE: return "Open Shutters"
		Listener.Site.RUIN: return "Clover in the Courtyard"
	if _targets.get("wash", 0.0) > 0.3: return "Tidepath"
	return "Fernlight"

func _next_song(theme: String = _opening_track()) -> String:
	var choices := _playlist.duplicate()
	choices.erase(MUSIC.find_key(_music.stream))
	if theme in choices: return theme
	if choices.size() == 1: return choices.front()
	# Draw again if we land on a piece tied to a particular site,
	# time, season or scale. The second draw can still pick the same piece.
	var track: String = choices[_rng.randi_range(0, choices.size() - 1)]
	if track in ["Folded Maps", "Clover in the Courtyard", "First Frost", "Where the Pines End", "Windowglow", "Lines of Latitude", "Orchard Steps", "Sounding Stone"]:
		if not _night(): choices.erase("Windowglow")
		track = choices[_rng.randi_range(0, choices.size() - 1)]
	return track

func _start_song() -> void:
	if _playlist.is_empty():
		_playlist = MUSIC.keys()
		_heard.clear()
	var region: String = _nearby.get("music", "")
	var theme := _opening_track()
	if region in REGIONAL and not _heard.has(region) and theme in ["Folded Maps", "Open Shutters", "Fernlight", "Tidepath"]:
		_heard[region] = true
		now_playing = REGIONAL[region].title
		_music.stream = REGIONAL[region].stream
	else:
		now_playing = _next_song(theme)
		_playlist.erase(now_playing)
		_music.stream = MUSIC[now_playing]
	_music.volume_linear = 0.0
	_music.play()

func _sample() -> void:
	var world := _renderer.world
	var climate: WorldClimateController = _renderer.environment
	var weather: Dictionary = _renderer.weather.values
	var ice: float = climate.report.get("sea_ice", weather.ice) if climate.automatic_weather else weather.ice
	var center := _renderer.view_center_cell()
	if _renderer.overview_weight >= 1.0:
		_targets = {"wind": 0.16 * weather.wind}
		return
	if center != _listen_at or world.revision != _listen_revision or _world_id != world.get_instance_id():
		_listen_at = center
		_listen_revision = world.revision
		_world_id = world.get_instance_id()
		_nearby = Listener.surroundings(world, center)
	_targets = Listener.gains(_nearby, weather, ice, _renderer.overview_weight, _renderer.wind_strength, climate.report)

func _process(delta: float) -> void:
	if not _renderer or not _renderer.world: return
	var music := _level("Music")
	var ambience := _level("Ambience")
	_until_sample -= delta
	var waiting := music > 0.0 and now_playing.is_empty()
	if waiting:
		# Leave time to hear the shore and trees between pieces. When the
		# player turns ambience off, keep the pause short.
		_gap -= delta * (4.0 if _music.stream and ambience == 0.0 else 1.0)
	# A landing in the last fraction of a gap should hear the new place.
	var start := waiting and _gap <= 0.0
	if start or (ambience > 0.0 and _until_sample <= 0.0):
		_sample()
		_until_sample = 0.16
	if start: _start_song()
	if not now_playing.is_empty():
		_fade(_music, music, 1.0 - exp(-delta * 12.0))
	var blend := 1.0 - exp(-delta * (12.0 if ambience == 0.0 else 2.35))
	if _nearby.has("balance"):
		for key in _panners:
			var panner := _panners[key]
			panner.pan = lerpf(panner.pan, _nearby.balance[key], blend)
	for key in _beds:
		_fade(_beds[key], ambience * _targets.get(key, 0.0), blend)

func _fade(voice: AudioStreamPlayer, target: float, blend: float) -> void:
	if target <= 0.0001 and (not voice.playing or voice.stream_paused): return
	if voice != _music and not voice.playing:
		voice.play(_rng.randf() * voice.stream.get_length())
	var volume := lerpf(voice.volume_linear, target, blend)
	if target <= 0.0001 and volume < 0.0003:
		voice.volume_linear = 0.0
		if voice == _music:
			voice.stream_paused = true
		else:
			voice.stop()
	else:
		if voice.stream_paused: voice.stream_paused = false
		voice.volume_linear = volume
