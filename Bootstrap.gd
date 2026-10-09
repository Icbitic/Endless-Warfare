extends Node

func _ready():
	var server = "--server-config" in OS.get_cmdline_user_args()
	var scene = load("res://server/server.tscn" if server else "res://Main.tscn")
	add_child(scene.instantiate())
