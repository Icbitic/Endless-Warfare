extends SceneTree

# Reproducible native-pixel art build. No runtime drawing or source overwrites.
const OUTPUT = "res://asset/animations/"
const PALETTE = [Color("486d65"), Color("658b7e"), Color("89a58b")]

func _initialize() -> void:
	var poses: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OUTPUT + "foliage-poses.json"))
	var original = Image.load_from_file("res://asset/Tiles.png")
	original.convert(Image.FORMAT_RGBA8)
	for name in ["tree", "bush"]:
		var plan: Dictionary = poses[name]
		var region: Array = plan.region
		var source = original.get_region(Rect2i(region[0], region[1], region[2], region[3]))
		var frames: Array[Image] = []
		for frame in range(8):
			frames.append(_pose(source, plan, frame))
		if _sheet(frames).save_png(OUTPUT + name + "-wind.png") != OK:
			quit(1)
			return
	for stage in ["young", "ripe"]:
		var plan: Dictionary = poses.crops
		var region: Array = plan[stage + "_region"]
		var sections = Image.create(40, 64, false, Image.FORMAT_RGBA8)
		sections.fill(Color.TRANSPARENT)
		for section in range(4):
			var source = original.get_region(Rect2i(region[0] + section * 8, region[1], 8, 8))
			var grass = original.get_pixel(0, 0)
			for y in range(8):
				for x in range(8):
					if source.get_pixel(x, y) == grass:
						source.set_pixel(x, y, Color.TRANSPARENT)
			for frame in range(8):
				sections.blit_rect(_pose(source, plan, frame), Rect2i(0, 0, 10, 8), Vector2i(section * 10, frame * 8))
		if sections.save_png(OUTPUT + stage + "-crops-wind.png") != OK:
			quit(1)
			return
	var ripples = Image.load_from_file(OUTPUT + "water-ripples-source.png")
	ripples.resize(256, 128, Image.INTERPOLATE_NEAREST)
	ripples.convert(Image.FORMAT_RGBA8)
	for y in range(128):
		for x in range(256):
			var color = ripples.get_pixel(x, y)
			# Native pixels use an exact three-color palette and binary alpha.
			if color.a < 0.5 or x % 64 < 3 or x % 64 >= 61 or y % 64 < 3 or y % 64 >= 61:
				ripples.set_pixel(x, y, Color.TRANSPARENT)
				continue
			var best = PALETTE[0]
			var distance = INF
			for candidate in PALETTE:
				var delta = Vector3(color.r - candidate.r, color.g - candidate.g, color.b - candidate.b).length_squared()
				if delta < distance:
					distance = delta
					best = candidate
			ripples.set_pixel(x, y, best)
	if ripples.save_png(OUTPUT + "water-ripples.png") != OK:
		quit(1)
		return
	print("ENVIRONMENT_ART: PASS — eight native-pixel frames, original art untouched")
	quit()

func _pose(source: Image, plan: Dictionary, frame: int) -> Image:
	var result = Image.create(source.get_width() + 2, source.get_height(), false, Image.FORMAT_RGBA8)
	result.fill(Color.TRANSPARENT)
	# JSON numbers are floats; packed integer rows keep membership exact.
	var tips = PackedInt32Array(plan.tip_rows)
	var crown = PackedInt32Array(plan.crown_rows)
	for y in range(source.get_height()):
		var lean: int = plan.tip_offsets[frame] if y in tips else (plan.crown_offsets[frame] if y in crown else 0)
		for x in range(source.get_width()):
			result.set_pixel(x + 1 + lean, y, source.get_pixel(x, y))
	return result

func _sheet(frames: Array[Image]) -> Image:
	var size = frames[0].get_size()
	var sheet = Image.create(size.x, size.y * frames.size(), false, Image.FORMAT_RGBA8)
	sheet.fill(Color.TRANSPARENT)
	for frame in range(frames.size()):
		sheet.blit_rect(frames[frame], Rect2i(Vector2i.ZERO, size), Vector2i(0, size.y * frame))
	return sheet
