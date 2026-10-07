@tool
extends EditorExportPlugin

# Godot's regular exporter skips .gdignore trees. Keep raw mod files identical
# in source and builds, rather than compiling scripts or remapping image paths.
func _get_name() -> String:
	return "EndlessWarfareRawMods"

func _export_begin(_features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
	_add_directory("res://mods")

func _add_directory(path: String) -> void:
	var directory = DirAccess.open(path)
	if not directory:
		return
	for file_name in directory.get_files():
		if file_name.begins_with(".") or file_name.ends_with(".uid") or file_name.ends_with(".import") or directory.is_link(file_name):
			continue
		var file_path = path.path_join(file_name)
		add_file(file_path, FileAccess.get_file_as_bytes(file_path), false)
	for folder in directory.get_directories():
		if not folder.begins_with(".") and not directory.is_link(folder):
			_add_directory(path.path_join(folder))
