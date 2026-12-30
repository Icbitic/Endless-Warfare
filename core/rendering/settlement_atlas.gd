extends RefCounted

# Six native floor repeats and wall pigments fit beside the seabed without
# another texture, material or draw pass. Order follows SettlementArt.Finish.
const ORIGIN = Vector2i(160, 0)
static var floors: Image = _image(preload("res://asset/structures/floor-finishes.png"))
static var joinery: Image = _image(preload("res://asset/structures/joinery.png"))

# Eight complete styles per sheet. Keep a single CPU copy for both chart
# samples and the nearest-sampled material, including headless previews.
const REGIONAL_ORIGIN = Vector2i(0, 816)
static var regional: Image = _regional()

static func _regional() -> Image:
	var sheets = BuiltinContent.REGIONAL_SHEETS + BuiltinContent.DISTRICT_SHEETS
	var result = Image.create(256, sheets.size() * 128, false, Image.FORMAT_RGBA8)
	var y := 0
	for path in sheets:
		var sheet = _image(load(path))
		result.blit_rect(sheet, Rect2i(0,0,256,128), Vector2i(0,y))
		y += 128
	return result

# Furnishings and the flush entrance inlay. Each sheet
# has the same row-major order as the regional finishes on the wire.
static func district_tile(part: int, row: int) -> Rect2i:
	var role = part - preload("res://core/world/settlement_art.gd").Part.HALL
	return Rect2i(row % 16 * 16, (BuiltinContent.REGIONAL_SHEETS.size() + role) * 128 + row / 16 * 16, 16, 16)

static func _image(texture: Texture2D) -> Image:
	var image := texture.get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

# Native streets occupy the last 96 x 64 pixels beside the seabed. Four
# connection bits select the junction. The two straight runs get four extra
# silhouettes each. Each channel holds one combination of street widths,
# with two three-bit palette indices for dirt and paving. Zero is bare land.
const LANE_ORIGIN = Vector2i(160, 80)
const PLAZA_ORIGIN = Vector2i(144, 80)
# NW, NE, SW, SE. The path mask uses row-major bits for a 3x3 neighbourhood.
const CORNERS = [1 | 2 | 8, 2 | 4 | 32, 8 | 64 | 128, 32 | 128 | 256]
const OFFSETS = [0, 3, 7, 4]
# The broader streets wear most of these banks flat. Leave some
# edges unbroken so the same notch does not return every sixteen pixels.
const EDGES = [
	[5, 5, 5, 5, 5, 6, 6, 6, 6, 6, 6, 5, 5, 5, 5, 5],
	[5, 5, 4, 4, 4, 4, 4, 5, 5, 5, 6, 6, 6, 6, 5, 5],
	[5, 5, 5, 6, 6, 5, 5, 5, 5, 6, 6, 7, 7, 6, 5, 5],
	[5, 5, 5, 4, 4, 4, 3, 3, 4, 4, 5, 5, 5, 5, 5, 5],
	[5, 5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 6, 6, 5, 5, 5],
]

# Distance into the first course of broken stone. Long joined runs of
# lichen are interrupted by the occasional bare chip. Four directions
# have different profiles so a break needn't read as a single box.
const CHIPS = [
	[1,1,1,2,4,4,3,3,2,0,0,0,1,2,2,1],
	[2,2,1,0,0,0,1,1,2,2,2,4,5,4,2,2],
	[1,1,0,0,1,2,2,1,0,0,0,0,2,3,3,2],
	[0,1,2,2,2,5,5,4,3,2,2,2,0,0,0,1],
]

# Fit all sixteen exposure masks in the last strip of the atlas. Green
# and blue hold the two source fracture inks before quarter clipping.
static func paint_wear(target: Image, fractures: Array[Image]) -> void:
	var base = target.get_height() - 16
	for y in 16:
		for x in 16:
			var cut = [-y + CHIPS[0][x], -x + CHIPS[1][y], x-15 + CHIPS[2][y], y-15 + CHIPS[3][x]]
			var marks = Color(0, fractures[0].get_pixel(x, y).r, fractures[1].get_pixel(x, y).r)
			for mask in 16:
				var depth = -1
				for side in 4:
					if mask & (1 << side): depth = maxi(depth, cut[side])
				marks.r8 = depth + 1
				target.set_pixel(mask * 16 + x, base + y, marks)

static func paint(target: Image) -> void:
	target.blit_rect(floors, Rect2i(Vector2i.ZERO, floors.get_size()), ORIGIN)
	target.blit_rect(joinery, Rect2i(Vector2i.ZERO, joinery.get_size()), ORIGIN + Vector2i(0,64))
	target.blit_rect(regional, Rect2i(Vector2i.ZERO, regional.get_size()), REGIONAL_ORIGIN)
	_lanes(target)

static func lane_tile(neighbors: int, pos: Vector2i) -> Vector2i:
	var slot = ((neighbors >> 1) & 1) | ((neighbors >> 2) & 2) | ((neighbors >> 3) & 4) | ((neighbors >> 4) & 8)
	if slot == 6 or slot == 9:
		var index = WorldTypes.coordinate_hash(pos.x, pos.y, 97229) % 5
		if index: slot = (15 if slot == 6 else 19) + index
	return LANE_ORIGIN + Vector2i(slot % 6, slot / 6) * 16

# A through street carries more traffic than the short passage to a door.
# Look up to seven cells each way, within the neighbouring chunk snapshot.
# All cells on the same straight run agree, even at a bend or crossroads.
static func street_axes(world: WorldData, cell: Vector2i, mask: int) -> int:
	var axes = 0
	if mask & 40 and _through_street(world, cell, Vector2i.RIGHT): axes |= 1
	if mask & 130 and _through_street(world, cell, Vector2i.DOWN): axes |= 2
	return axes

static func _through_street(world: WorldData, cell: Vector2i, along: Vector2i) -> bool:
	var length = 1
	for direction in [along, -along]:
		var p = cell
		while length < 8:
			p += direction
			if world.get_cell(p.x, p.y, WorldTypes.Layer.PATH) not in [WorldTypes.Tile.STONE_ROAD, WorldTypes.Tile.DIRT_ROAD]: break
			length += 1
	return length == 8

# A filled 2x2 block is continuous ground. A turn with a missing
# diagonal keeps the same open corner as an isolated footpath.
static func paved_corners(mask: int) -> int:
	var corners := 0
	for i in 4:
		if (mask & CORNERS[i]) == CORNERS[i]: corners |= 1 << i
	return corners

static func _lanes(image: Image) -> void:
	# The final tile supplies the continuous interior in settlement_lane().
	for tile in 25:
		var plaza := tile == 24
		var at = PLAZA_ORIGIN if plaza else LANE_ORIGIN + Vector2i(tile % 6, tile / 6) * 16
		var kind = tile if tile < 16 or plaza else (6 if tile < 20 else 9)
		var variant = 0 if tile < 16 else (tile % 4) + 1
		for y in 16:
			for x in 16:
				var key = WorldTypes.coordinate_hash((x + OFFSETS[y / 4]) / 4, y / 2, tile + 721)
				var row = y / 4
				var u = (x + OFFSETS[row]) % 16
				var stone = 4 + (row + int(u > 6) + tile) % 2
				if u in [0, 7] or y % 4 == 3: stone = 3
				elif y % 4 == 0: stone += 1
				var tones = Color(0, 0, 0, 0)
				for axes in 4:
					var depth = 14 if plaza else _street_depth(kind, variant, x, y, axes)
					if depth <= 0: continue
					var dirt = 4 + int(key % 7 == 0)
					var slab = stone
					if depth <= 2:
						dirt = 1 + key % 2
						slab = dirt
					elif depth <= 4: dirt = 3 if key % 4 else 4
					elif depth <= 6 and key % 3 == 1: dirt = 3
					elif key % 15 == 0 and (x + OFFSETS[row]) % 4 < 2 and y % 2 == 1: dirt = 6
					# The ground between two cart wheels stays lighter on
					# long runs. Feet wear the strip away at crossings.
					if depth > 6 and ((kind == 6 and axes & 1) or (kind == 9 and axes & 2)):
						var across = y if kind == 6 else x
						var along = x if kind == 6 else y
						var ridge: int = EDGES[variant][along] - 1
						if absi(across * 2 - 15) < ridge: dirt = maxi(dirt, 5)
					tones[axes] = (dirt | (slab << 3)) / 255.0
				image.set_pixelv(at + Vector2i(x, y), tones)

static func _street_depth(kind: int, variant: int, x: int, y: int, axes: int) -> int:
	var dx = x * 2 - 15
	var dy = y * 2 - 15
	if kind == 6 or kind == 9:
		var along = x if kind == 6 else y
		var side = dy if kind == 6 else dx
		var radius: int = EDGES[variant][along] if side < 0 else EDGES[(variant + 2) % 5][15 - along]
		if axes & (1 if kind == 6 else 2):
			radius = clampi(radius + 2, 5, 7)
		return radius * 2 - absi(side)
	var east_west = 14 if axes & 1 else 10
	var north_south = 14 if axes & 2 else 10
	var vertical = kind & (1 if dy < 0 else 8)
	var horizontal = kind & (2 if dx < 0 else 4)
	var depth = 10 - roundi(sqrt(dx * dx + dy * dy))
	if vertical: depth = maxi(depth, north_south - absi(dx))
	if horizontal: depth = maxi(depth, east_west - absi(dy))
	if vertical and horizontal:
		depth = maxi(depth, 15 + mini(east_west, north_south) - absi(dx) - absi(dy))
	return depth
