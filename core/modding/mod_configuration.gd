class_name ModConfiguration
extends RefCounted

# Built once at startup, then used to create isolated runtime instances per session.
var content = ContentRegistry.new()
var behaviors: Dictionary = {}
var systems: Dictionary = {}
var commands: Dictionary = {}
var errors: Array[String] = []
var sealed: bool = false

static func empty() -> ModConfiguration:
	var config = ModConfiguration.new()
	config.content.freeze([], {})
	config.sealed = true
	return config
