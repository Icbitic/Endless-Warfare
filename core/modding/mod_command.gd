class_name ModCommand
extends RefCounted

# Validation runs on receipt AND on execution; the world can change while queued.
func validate(_context: ModContext, _payload: Dictionary, _actor: int) -> Error:
	return ERR_UNAVAILABLE

func execute(_context: ModContext, _payload: Dictionary, _actor: int) -> Error:
	return ERR_UNAVAILABLE
