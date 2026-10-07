extends Node

# Godot owns file rotation and stdout capture. This facade adds typed levels,
# a bounded diagnostic history and a signal for optional in-game subscribers.
signal message_logged(level: int, message: String)
enum Level { DEBUG, INFO, WARNING, ERROR }
const MAX_RECORDS = 128
var minimum_level: Level = Level.INFO
var records: Array[Dictionary] = []

func debug(message: Variant) -> void:
	_log(Level.DEBUG, str(message))
func info(message: Variant) -> void:
	_log(Level.INFO, str(message))
func warn(message: Variant) -> void:
	_log(Level.WARNING, str(message))
func error(message: Variant) -> void:
	_log(Level.ERROR, str(message))

func _log(level: Level, message: String) -> void:
	if level < minimum_level:
		return
	var time = Time.get_time_string_from_system()
	records.append({"time": time, "level": level, "message": message})
	if records.size() > MAX_RECORDS:
		records.pop_front()
	print("[%s] [%s] %s" % [time, Level.keys()[level], message])
	message_logged.emit(level, message)
