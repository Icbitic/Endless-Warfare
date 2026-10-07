class_name DesktopShortcuts
extends Node

# Platform/window actions run before GUI text editing and world input. The
# composition root owns saving and closing, including multiplayer save policy.
signal close_requested
signal save_requested
signal fullscreen_requested

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed:
		return
	for action in [&"window_close", &"game_save", &"window_fullscreen"]:
		if not event.is_action_pressed(action, true, true):
			continue
		get_viewport().set_input_as_handled()
		if event.echo:
			return
		match action:
			&"window_close": close_requested.emit()
			&"game_save": save_requested.emit()
			&"window_fullscreen": fullscreen_requested.emit()
		return
