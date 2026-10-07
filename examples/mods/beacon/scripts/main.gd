extends ModEntrypoint

func register(api: ModRegistration) -> void:
	api.register_behavior("lamp", "scripts/lamp.gd", 5)
	api.register_system("clock", "scripts/clock.gd", 20)
	api.register_command("reset", "scripts/reset.gd")
