extends Node

var version = "0.4.0"
var server_address = "127.0.0.1"
var server_port = 24567
var server_tls = false
var server_ca = ""

func _ready():
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://settings.json"))
	if value is Dictionary:
		if value.get("server_address") is String:
			server_address = value.server_address
		if DataChecks.integer(value.get("server_port"), 1024, 65535):
			server_port = int(value.server_port)
		if value.get("server_tls") is bool:
			server_tls = value.server_tls
		if value.get("server_ca") is String:
			server_ca = value.server_ca
