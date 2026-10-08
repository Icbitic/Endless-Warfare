extends Node

var version: String = "0.3.0"
var map_size: int = 256
var world_seed: int = 12345
var saven_path: String = "user://test_saven"
var save_before_quit: bool = true
var autosave_interval_seconds: int = 300
var save_retention: int = SaveDatabase.DEFAULT_RETENTION

func _ready() -> void:
	var file = FileAccess.open("res://settings.json", FileAccess.READ)
	if not file:
		push_warning("Unable to load settings.json; using defaults.")
		return
	var data: Variant = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		push_warning("Invalid settings.json; using defaults.")
		return
	if SaveService.integer(data.get("map_size"), 16, WorldTypes.MAX_WORLD_SIZE):
		map_size = int(data.map_size)
	if SaveService.integer(data.get("world_seed"), 0, 2147483647):
		world_seed = int(data.world_seed)
	if data.get("saven_path") is String and data.saven_path.begins_with("user://"):
		saven_path = data.saven_path
	if data.get("save_before_quit") is bool:
		save_before_quit = data.save_before_quit
	if SaveService.integer(data.get("autosave_interval_seconds"), 0, 3600):
		autosave_interval_seconds = int(data.autosave_interval_seconds)
	if SaveService.integer(data.get("save_retention"), 2, SaveDatabase.MAX_RETENTION):
		save_retention = int(data.save_retention)

func check_compatibility(supported: Variant) -> bool:
	if supported is String:
		return version.match(supported)
	if supported is Array:
		for pattern in supported:
			if pattern is String and version.match(pattern):
				return true
	return false
