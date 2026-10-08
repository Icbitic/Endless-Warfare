class_name ModManager
extends Node

var configuration: ModConfiguration
var last_error: String = ""

func configure_session(session: GameSession, paths: Array[String], game_version: String) -> Error:
	if session.world != null or session.is_generating() or configuration != null:
		last_error = "Changing mods requires restarting the game."
		return ERR_BUSY
	var result = ModLoader.new().build(paths, game_version)
	if result.error != OK:
		last_error = result.message
		return result.error
	var error = session.configure_mods(result.configuration)
	if error != OK:
		last_error = "Cannot change mods during a network session."
		return error
	configuration = result.configuration
	last_error = ""
	return OK

func list_mods() -> String:
	var descriptions: Array[String] = []
	if configuration:
		for mod in configuration.content.profile():
			descriptions.append("%s %s (%s)" % [mod.id, mod.version, mod.kind])
	return "Mods loaded: " + ", ".join(descriptions) if not descriptions.is_empty() else "No mods were loaded."
