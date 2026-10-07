class_name ModManager
extends Node

signal packs_loaded
signal packs_loaded_off
signal pack_loaded(id: String)
var packs: Dictionary[String, Dictionary] = {}
var _instances: Dictionary[String, WeakRef] = {}
var configuration: ModConfiguration
var last_error: String = ""

func configure_session(session: GameSession, paths: Array[String]) -> Error:
	if session.world != null or session.is_generating() or configuration != null or not packs.is_empty():
		last_error = "Changing mods requires restarting the game."
		return ERR_BUSY
	var result = ModLoader.new().build(paths, get_node("/root/Settings").version)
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

func import_packs(path: String) -> Error:
	var directory = DirAccess.open(path)
	if directory == null:
		return ERR_FILE_BAD_PATH
	var folders = directory.get_directories()
	folders.sort() # Stable load order on every platform.
	for folder in folders:
		var manifest_path = path.path_join(folder).path_join("info.json")
		if FileAccess.file_exists(manifest_path):
			var error = import_pack(manifest_path)
			if error != OK:
				get_node("/root/GameLogger").warn("Mod rejected (%s): %s" % [error_string(error), manifest_path])
	packs_loaded.emit()
	return OK

func import_pack(manifest_path: String) -> Error:
	if configuration != null:
		last_error = "Legacy scene packs cannot be mounted in a configured session."
		return ERR_BUSY
	var file = FileAccess.open(manifest_path, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	var manifest: Variant = JSON.parse_string(file.get_as_text())
	if not valid_manifest(manifest):
		return ERR_INVALID_DATA
	if not manifest.enabled:
		return OK
	if packs.has(manifest.id):
		return ERR_ALREADY_EXISTS
	if not get_node("/root/Settings").check_compatibility(manifest.game_versions):
		return ERR_UNAVAILABLE
	var pack_path: String = manifest_path.get_base_dir().path_join(manifest.pack)
	var pack_file = FileAccess.open(pack_path, FileAccess.READ)
	if pack_file == null or pack_file.get_length() < 20:
		return ERR_FILE_CORRUPT
	var magic = pack_file.get_32()
	pack_file.get_32() # Godot validates the PCK format when mounting.
	var major = pack_file.get_32()
	var minor = pack_file.get_32()
	if magic != 0x43504447 or major != 4 or minor > Engine.get_version_info().minor:
		return ERR_FILE_UNRECOGNIZED
	# A content pack cannot replace already mounted game files.
	if not ProjectSettings.load_resource_pack(pack_path, false):
		return ERR_FILE_CORRUPT
	if not ResourceLoader.exists(manifest.entry_scene, "PackedScene"):
		return ERR_FILE_NOT_FOUND
	var entry = load(manifest.entry_scene)
	if not entry is PackedScene:
		return ERR_INVALID_DATA
	manifest["scene"] = entry
	packs[manifest.id] = manifest
	pack_loaded.emit(manifest.id)
	return OK

static func valid_manifest(value: Variant) -> bool:
	if not value is Dictionary or not value.has_all(["schema_version", "id", "version", "game_versions", "enabled", "pack", "entry_scene"]):
		return false
	if not SaveService.integer(value.schema_version, 1, 1) or not value.enabled is bool:
		return false
	for key in ["id", "version", "pack", "entry_scene"]:
		if not value[key] is String or value[key].is_empty():
			return false
	if not value.id.is_valid_identifier() or value.pack.get_file() != value.pack or not value.pack.ends_with(".pck"):
		return false
	var prefix: String = "res://mod_content/" + value.id + "/"
	if not value.entry_scene.begins_with(prefix) or ".." in value.entry_scene or not value.entry_scene.ends_with(".tscn"):
		return false
	if not value.game_versions is Array or value.game_versions.is_empty():
		return false
	for version in value.game_versions:
		if not version is String or version.is_empty():
			return false
	return true

func activate_packs(parent: Node) -> void:
	for id in packs:
		if _instances.has(id) and is_instance_valid(_instances[id].get_ref()):
			continue
		var node: Node = packs[id].scene.instantiate()
		node.name = id
		parent.add_child(node)
		_instances[id] = weakref(node)

func clear_loaded_packs() -> int:
	var count = packs.size()
	for reference in _instances.values():
		var node = reference.get_ref()
		if is_instance_valid(node):
			node.queue_free()
	_instances.clear()
	packs.clear()
	packs_loaded_off.emit()
	# Godot cannot unmount PCKs; restart to fully unload a mod's resources.
	return count

func get_packs() -> Dictionary:
	return packs.duplicate(true)

func list_mods() -> String:
	if configuration:
		var descriptions: Array[String] = []
		for mod in configuration.content.profile():
			descriptions.append("%s %s (%s)" % [mod.id, mod.version, mod.kind])
		return "Mods loaded: " + ", ".join(descriptions) if not descriptions.is_empty() else "No mods were loaded."
	return "Mods loaded: " + ", ".join(packs.keys()) if not packs.is_empty() else "No mods were loaded."
