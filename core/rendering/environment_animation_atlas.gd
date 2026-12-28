class_name EnvironmentAnimationAtlas
extends RefCounted

# The artist keeps the full crop strips. Only the first, planted pose and
# its side margins belong to the runtime atlas and the shadow pass.
enum Kind { STILL, CROP }
const ART = "res://asset/animations/"

static func compile(base: Image, crops: Array) -> Dictionary:
	var entries: Array[Dictionary] = []
	for stage in range(1, 3):
		var sheet: Image = load(ART + ("young" if stage == 1 else "ripe") + "-crops-wind.png").get_image()
		for section in range(4):
			entries.append({"source": crops[stage][section], "image": sheet.get_region(Rect2i(section * 20, 0, 20, WorldTypes.CELL_PIXELS)), "kind": Kind.CROP, "padding": 2})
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
		if not lookup.has(entry.source):
			lookup[entry.source] = []
		lookup[entry.source].append({"region": Rect2(Vector2i(x,y),size), "kind": entry.kind, "padding": entry.padding})
		x += size.x
		row_height = maxi(row_height, size.y)
	var height = y + row_height
	# Enforce the texture budget while keeping the base atlas usable.
	if height > 4096:
		return {"image": base, "lookup": {}}
	var atlas = Image.create(width, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
	for entry in entries:
		atlas.blit_rect(entry.image, Rect2i(Vector2i.ZERO, entry.image.get_size()), entry.origin)
	return {"image": atlas, "lookup": lookup}
