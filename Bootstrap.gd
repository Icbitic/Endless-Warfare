extends Node

func _ready():
	var server = "--server-config" in OS.get_cmdline_user_args()
	var required = ["ClusterKernel", "TerrainKernel"]
	for kernel in required:
		if not ClassDB.class_exists(kernel):
			push_error("Missing required native kernel %s; run python3 tools/build_native.py" % kernel)
			get_tree().quit(1)
			return
	if not server and OS.has_feature("local_play") and "--connect" not in OS.get_cmdline_user_args():
		var overlay = CanvasLayer.new()
		overlay.layer = 10
		add_child(overlay)
		overlay.add_child(load("res://ui/local_play.gd").new())
		return
	var scene = load("res://server/server.tscn" if server else "res://Main.tscn")
	add_child(scene.instantiate())
