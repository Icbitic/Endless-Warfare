extends Node

func _ready():
	if not ClassDB.class_exists("RenderKernel"):
		push_error("Missing client extension. Run python3 tools/build_native.py")
		get_tree().quit(1)
		return
	if OS.has_feature("local_play") and "--connect" not in OS.get_cmdline_user_args():
		var overlay = CanvasLayer.new()
		overlay.layer = 10
		add_child(overlay)
		overlay.add_child(load("res://ui/local_play.gd").new())
		return
	var scene = load("res://Main.tscn")
	add_child(scene.instantiate())
