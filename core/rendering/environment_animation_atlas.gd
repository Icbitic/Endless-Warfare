class_name EnvironmentAnimationAtlas
extends RefCounted

# Immutable frame strips compiled once. Workers never paint or advance frames.
enum Kind { STILL, WATER, SHORE, GRASS, FOLIAGE, CROP }
const FRAMES = 8
const ART = "res://asset/animations/"

static func compile(base: Image, terrain: Array[Rect2], crops: Array) -> Dictionary:
	var poses: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ART + "foliage-poses.json"))
	var entries: Array[Dictionary] = []
	for name in ["tree", "bush"]:
		var values: Array = poses[name].region
		var image: Image = load(ART + name + "-wind.png").get_image()
		entries.append({"source": Rect2(values[0], values[1], values[2], values[3]), "image": image, "kind": Kind.FOLIAGE, "padding": 1})
	for stage in range(1, 3):
		var sheet: Image = load(ART + ("young" if stage == 1 else "ripe") + "-crops-wind.png").get_image()
		for section in range(4):
			entries.append({"source": crops[stage][section], "image": sheet.get_region(Rect2i(section * 10, 0, 10, 64)), "kind": Kind.CROP, "padding": 1})
	var seen = {}
	for region in terrain:
		if seen.has(region):
			continue
		seen[region] = true
		var strip = _grass_strip(base.get_region(Rect2i(region)), base.get_pixel(0, 0), poses.grass)
		if strip != null:
			entries.append({"source": region, "image": strip, "kind": Kind.GRASS, "padding": 0})
	var width = base.get_width()
	var x = 0
	var y = base.get_height()
	var row_height = 0
	var lookup = {}
	for entry in entries:
		var size: Vector2i = entry.image.get_size()
		if x + size.x > width:
			x = 0
			y += row_height
			row_height = 0
		entry.origin = Vector2i(x, y)
		lookup[entry.source] = {"region": Rect2(x, y, size.x, size.y / FRAMES), "kind": entry.kind, "padding": entry.padding}
		x += size.x
		row_height = maxi(row_height, size.y)
	var height = y + row_height
	# A mod atlas already at the texture budget keeps its static art usable.
	if height > 4096:
		return {"image": base, "lookup": {}}
	var atlas = Image.create(width, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
	for entry in entries:
		atlas.blit_rect(entry.image, Rect2i(Vector2i.ZERO, entry.image.get_size()), entry.origin)
	return {"image": atlas, "lookup": lookup}

static func _grass_strip(source: Image, ground: Color, plan: Dictionary) -> Image:
	var colors: Array[int] = []
	for hex in plan.blade_colors:
		colors.append(Color(hex).to_rgba32())
	var visited = {}
	var blades: Array[Array] = []
	for y in range(8):
		for x in range(8):
			var first = Vector2i(x, y)
			if visited.has(first) or source.get_pixelv(first).to_rgba32() not in colors:
				continue
			var cells: Array[Vector2i] = [first]
			visited[first] = true
			var bounds = Rect2i(first, Vector2i.ONE)
			var head = 0
			while head < cells.size():
				var pos = cells[head]
				head += 1
				bounds = bounds.merge(Rect2i(pos, Vector2i.ONE))
				for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					var next = pos + step
					if Rect2i(0, 0, 8, 8).has_point(next) and not visited.has(next) and source.get_pixelv(next).to_rgba32() in colors:
						visited[next] = true
						cells.append(next)
			if bounds.size.y >= 2 and bounds.size.y <= 4 and bounds.size.x <= 3:
				blades.append(cells)
	if blades.is_empty():
		return null
	var strip = Image.create(8, 64, false, Image.FORMAT_RGBA8)
	for frame in range(FRAMES):
		var pixels: Image = source.duplicate()
		for blade in blades:
			var root = -1
			for pos in blade:
				root = maxi(root, pos.y)
			var lean: int = plan.tip_offsets[frame]
			var fits = true
			for pos in blade:
				if pos.y == root:
					continue
				var target: Vector2i = pos + Vector2i(lean, 0)
				if not Rect2i(0, 0, 8, 8).has_point(target) or (source.get_pixelv(target).to_rgba32() != ground.to_rgba32() and target not in blade):
					fits = false
			if not fits:
				continue
			for pos in blade:
				if pos.y != root:
					pixels.set_pixelv(pos, ground)
			for pos in blade:
				if pos.y != root:
					pixels.set_pixelv(pos + Vector2i(lean, 0), source.get_pixelv(pos))
		strip.blit_rect(pixels, Rect2i(0, 0, 8, 8), Vector2i(0, frame * 8))
	return strip
