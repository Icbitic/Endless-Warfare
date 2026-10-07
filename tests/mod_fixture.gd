class_name ModFixture
extends RefCounted

static func install(directory: String, include_code: bool = true) -> void:
	for id in ["orchard", "beacon"] if include_code else ["orchard"]:
		copy_tree("res://examples/mods/" + id, directory.path_join(id))
		var path = directory.path_join(id).path_join("info.json")
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		manifest.enabled = true
		write_json(path, manifest)

static func copy_tree(source: String, destination: String) -> void:
	DirAccess.make_dir_recursive_absolute(destination)
	var directory = DirAccess.open(source)
	for name in directory.get_files():
		if name.ends_with(".uid") or name.ends_with(".import"):
			continue
		DirAccess.copy_absolute(source.path_join(name), destination.path_join(name))
	for name in directory.get_directories():
		copy_tree(source.path_join(name), destination.path_join(name))

static func write_json(path: String, value: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(value))
	file.close()

static func remove_tree(path: String) -> void:
	var directory = DirAccess.open(path)
	if not directory:
		return
	for name in directory.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	for name in directory.get_directories():
		remove_tree(path.path_join(name))
	DirAccess.remove_absolute(path)
