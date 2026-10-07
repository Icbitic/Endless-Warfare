extends SceneTree

# Tiny, reproducible pixel patterns kept separate from the original atlas.
# godot --headless --path . --script tools/build_beach_art.gd [-- --check]
const SOURCE = "res://asset/terrain/beach-sand.json"
const TARGET = "res://asset/terrain/beach-sand.png"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SOURCE))
	var sheet = Image.create(32, 8, false, Image.FORMAT_RGBA8)
	for tile in range(4):
		for y in range(8):
			for x in range(8):
				sheet.set_pixel(tile * 8 + x, y, Color(plan.palette[plan.tiles[tile][y][x]]))
	var okay = false
	if "--check" in OS.get_cmdline_user_args():
		var actual = Image.load_from_file(TARGET)
		if actual != null:
			actual.convert(Image.FORMAT_RGBA8)
			okay = actual.get_size() == sheet.get_size() and actual.get_data() == sheet.get_data()
	else:
		okay = sheet.save_png(TARGET) == OK
	if not okay:
		push_error("Beach art differs from its source patterns or could not be saved")
	print("BEACH_ART_RESULT: ", "PASS" if okay else "FAIL")
	quit(0 if okay else 1)
