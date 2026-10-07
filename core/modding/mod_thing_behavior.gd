class_name ModThingBehavior
extends RefCounted

# One behavior object handles all matching things, in batches, on the host.
# Instance records contain position: Vector2i, layer: int, definition: String.
func created(_context: ModContext, _instance: Dictionary) -> void:
	pass

func removed(_context: ModContext, _instance: Dictionary) -> void:
	pass

func tick(_context: ModContext, _instances: Array, _tick: int) -> void:
	pass

func interact(_context: ModContext, _instance: Dictionary, _actor: int) -> Error:
	return ERR_UNAVAILABLE
