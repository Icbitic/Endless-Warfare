extends ModCommand

func validate(context: ModContext, payload: Dictionary, _actor: int) -> Error:
	if payload.size() != 1 or not SaveService.pair(payload.get("position"), 0, WorldTypes.MAX_WORLD_SIZE - 1, true):
		return ERR_INVALID_PARAMETER
	var position = Vector2i(payload.position[0], payload.position[1])
	return OK if context.contains(position) and context.get_cell(position, 5) == "beacon:lamp" else ERR_DOES_NOT_EXIST

func execute(context: ModContext, payload: Dictionary, _actor: int) -> Error:
	var instance = {"position": Vector2i(payload.position[0], payload.position[1]), "layer": 5, "definition": "beacon:lamp"}
	return context.set_thing_state(instance, {"charge": 0})
