extends SceneTree

func _initialize():
	var paths: Array[String] = []
	_collect("res://", paths)
	var failed: Array[String] = []
	for path in paths:
		var resource = load(path)
		if resource == null or (resource is GDScript and not resource.is_abstract() and not resource.can_instantiate()):
			failed.append(path)
	print("RESOURCE_CHECK: ", paths.size(), " resources, failed: ", failed)
	quit(1 if not failed.is_empty() else 0)

func _collect(path: String, paths: Array[String]):
	var dir = DirAccess.open(path)
	for name in dir.get_files():
		if name.get_extension() in ["gd", "tscn", "tres"]:
			paths.append(path.path_join(name))
	for name in dir.get_directories():
		var child = path.path_join(name)
		if not name.begins_with(".") and name not in ["script_templates", "builds"] and not FileAccess.file_exists(child.path_join(".gdignore")):
			_collect(child, paths)
