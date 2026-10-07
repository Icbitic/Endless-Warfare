extends ModThingBehavior

func created(context: ModContext, instance: Dictionary) -> void:
	context.set_thing_state(instance, {"charge": 0})

func tick(context: ModContext, instances: Array, _tick: int) -> void:
	for instance in instances:
		var state = context.get_thing_state(instance)
		state.charge = mini(100, int(state.get("charge", 0)) + 1)
		context.set_thing_state(instance, state)

func interact(context: ModContext, instance: Dictionary, _actor: int) -> Error:
	return context.set_thing_state(instance, {"charge": 0})
