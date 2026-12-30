extends RefCounted

# All measurements are apparent native pixels at the game's 55 degree pitch.
# Project the top and front of a piece onto the same grid as the boards.
# Its closed solids cast into the normal shadow map. The surface map moves
# each receiving point back up the camera ray to the corresponding height.
const Art = preload("res://core/world/settlement_art.gd")
const P = Art.Part
const RISE = {
	P.PANTRY: 10, P.BOOKS: 10, P.DINING: 5, P.BENCH: 4, P.WORKBENCH: 6,
	P.SAILCLOTH: 3, P.PARTITION: 6, P.RUNNER: 0, P.STOVE: 8, P.STOOL: 5,
	P.CHEST: 6, P.LAMP: 5, P.WRITING: 5, P.CROCKS: 5, P.SACK: 5, P.BOX: 6,
	P.CHAIR: 5, P.KEG: 8, P.WOOD: 4, P.BOWLS: 5, P.ANVIL: 5, P.FORGE: 6,
	P.WHEAT: 5, P.GRINDSTONE: 3, P.TACKLE: 1, P.WHEEL: 2, P.SLATE: 7, P.RUINED: 1,
	P.DOOR: 10, P.SIDE_DOOR: 10, P.JAMB: 1, P.SIDE_JAMB: 1, P.COLD_STOVE: 8,
	P.HALL: 7, P.WORKSHOP: 6, P.REMAINS: 5, P.THRESHOLD: 0, P.HALL_LEFT: 6, P.HALL_RIGHT: 6,
}

var surface: Image
var caster: ShadowCasterProfile

func _init(ink: Image, index: int) -> void:
	var size = ink.get_size()
	surface = Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var kind = index % Art.VERTICAL if index < P.STOVE else index
	var bed = kind < P.PANTRY
	var rise: int = 4 if bed else RISE[kind]
	if not rise: return
	var bounds = ink.get_used_rect()
	var full = Rect2i()
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			if ink.get_pixel(x, y).a < .99: continue
			var pixel = Rect2i(x, y, 1, 1)
			full = full.merge(pixel) if full.has_area() else pixel
	if kind >= P.HALL: full = Rect2i(1, 0, 14, 15)
	var base = full.end.y
	var top = full.position.y + rise
	var solids = [_box(full.position.x + 1, top, full.size.x - 2, maxi(1, base - top - 1), rise)]
	# A closed leaf spans the opening and meets the lintel at wall height.
	# Keeping the furniture inset here would leave a slit at each jamb.
	if kind == P.DOOR:
		solids = [_box(0, 7, 16, 2, rise)]
	elif kind == P.SIDE_DOOR:
		solids = [_box(7, 0, 2, 16, rise)]
	elif kind == P.LAMP:
		solids.append(_box(7, 11, 2, 2, 10))
	caster = ShadowCasterProfile.new({"anchor":[0,0], "parts":solids})
	for y in range(full.position.y, full.end.y):
		for x in range(full.position.x, full.end.x):
			if kind < P.HALL and ink.get_pixel(x,y).a < .99: continue
			var u = x - full.position.x
			var v = y - full.position.y
			var h = minf(float(rise), float(base - y) - 0.5)
			var normal = Vector3.UP
			if h < rise:
				normal = Vector3(0, 0.12, 1)
			elif y + rise == base - 1:
				normal = Vector3(0, 1, 1)
			elif v == 1:
				normal = Vector3(0, 1, -0.7)
			if kind == P.LAMP and y < 7 and x >= 5 and x <= 10:
				h = 11.0 - y
				normal = Vector3((x - 7.5) * .5, 0.6, 1)
			if bed:
				# A soft bolster and blanket above the low timber frame.
				var edge = minf(minf(u, full.size.x-1-u), minf(v, base-y-rise-1))
				if edge > 0.0:
					h += minf(1.0, edge * .5)
					normal = Vector3(clampf(u-3.0, -1, 0) + clampf(u-full.size.x+4.0, 0, 1), 2,
						clampf(v-2.0, -1, 0) + clampf(y+rise-base+4.0, 0, 1))
			if u <= 1: normal.x = -0.85
			if u >= full.size.x - 2: normal.x = 0.85
			var rgb = normal.normalized() * 0.5 + Vector3.ONE * 0.5
			surface.set_pixel(x,y, Color(rgb.x, rgb.y, rgb.z, h / 16.0))

static func _box(x: int, y: int, w: int, d: int, h: int) -> Dictionary:
	return {"kind":"box", "center":[(x + w * .5) * .5, h * .25, (y + d * .5) * .5],
		"size":[w * .5, h * .5, d * .5]}
