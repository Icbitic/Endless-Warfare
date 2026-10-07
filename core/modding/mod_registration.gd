class_name ModRegistration
extends RefCounted

var _config: ModConfiguration
var _package: ModPackage

func _init(config: ModConfiguration, package: ModPackage) -> void:
	_config = config
	_package = package

func register_behavior(id: String, script_path: String, interval_ticks: int = 20) -> Error:
	return _register(id, script_path, interval_ticks, "behavior")

func register_system(id: String, script_path: String, interval_ticks: int = 1) -> Error:
	return _register(id, script_path, interval_ticks, "system")

func register_command(id: String, script_path: String) -> Error:
	return _register(id, script_path, 1, "command")

func _register(local_id: String, path: String, interval: int, kind: String) -> Error:
	if _config.sealed:
		return ERR_LOCKED
	var id: String = _package.manifest.id + ":" + local_id
	var destination: Dictionary = _config.behaviors if kind == "behavior" else (_config.systems if kind == "system" else _config.commands)
	if not ModData.identifier(local_id) or interval < 1 or interval > 12000 or destination.has(id):
		return _fail(ERR_INVALID_DATA, "Invalid or duplicate registration: " + id)
	var script = _package.load_script(path)
	if not script or not script.can_instantiate():
		return _fail(ERR_INVALID_DATA, "Cannot load script: " + path)
	var instance = script.new()
	var valid = instance is ModThingBehavior if kind == "behavior" else (instance is ModSystem if kind == "system" else instance is ModCommand)
	if not valid:
		return _fail(ERR_INVALID_DATA, "Wrong SDK base class: " + path)
	destination[id] = {"owner": _package.manifest.id, "script": script, "interval": interval}
	return OK

func _fail(error: Error, detail: String) -> Error:
	_config.errors.append(detail)
	return error
