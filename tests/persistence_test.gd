extends SceneTree

func _initialize():
	call_deferred("_run")

func _run():
	# An external test script can run against a PCK that intentionally excludes
	# tests. Resolve its companion relative to this script, not the packed root.
	var suite = load(get_script().resource_path.get_base_dir().path_join("persistence_suite.gd"))
	if suite == null:
		quit(1)
		return
	root.add_child(suite.new())
