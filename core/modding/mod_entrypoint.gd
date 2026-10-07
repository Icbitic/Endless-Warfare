class_name ModEntrypoint
extends RefCounted

# Code mods extend this entrypoint. Registration happens before any world exists.
func register(_api: ModRegistration) -> void:
	pass
