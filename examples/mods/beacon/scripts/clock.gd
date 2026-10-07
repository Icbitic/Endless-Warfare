extends ModSystem

var _initialized: bool = false

func world_ready(_context: ModContext) -> void:
	_initialized = true

func tick(context: ModContext, _tick: int) -> void:
	if _initialized:
		context.set_state("seconds_active", int(context.get_state("seconds_active", 0)) + 1)

func shutdown(_context: ModContext) -> void:
	_initialized = false
