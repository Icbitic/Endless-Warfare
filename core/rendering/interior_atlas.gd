extends RefCounted

# Cutaway furniture is drawn on the same native grid as the boards and
# wall caps. No subpixel transforms, transparent margins or scaling at use.
const Art = preload("res://core/world/settlement_art.gd")
const P = Art.Part
const TILE = WorldTypes.CELL_PIXELS
const SIZE = Vector2i(16, 5) * TILE

var art = Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
var relief = Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
var profiles: Dictionary[int, ShadowCasterProfile] = {}
var window_frames: Array[ShadowCasterProfile] = []

# The two five-pixel lights share the frame painted by sash_glass.
# Use the original opening in tile units, on the inner face of the wall.
# The lintel also closes the roof up to the sash. A full overhanging
# roof tile here would clip the top half of both panes.
static func _frame(outward: Vector2) -> ShadowCasterProfile:
	var wall = WorldTypes.CELL_SIZE
	var overlap = ShadowCasterProfile.CONTACT_OVERLAP
	var sill = (0.36 * wall + overlap) / FoliageChunkBuilder.HEIGHT_SCALE
	var head = (1.16 * wall + overlap) / FoliageChunkBuilder.HEIGHT_SCALE
	var pieces = [
		_frame_piece(outward, Rect2(0, head, 8, 5.5 - head), 3.25, 1.5),
		_frame_piece(outward, Rect2(0, 0, 8, sill)),
	]
	for x in [0.0, 3.5, 7.0]:
		pieces.append(_frame_piece(outward, Rect2(x, sill, 1, head - sill)))
	return ShadowCasterProfile.new({"anchor":[4,4], "parts":pieces})

static func _frame_piece(outward: Vector2, face: Rect2, inset: float = 2.5, depth: float = 0.25) -> Dictionary:
	var tangent = Vector2(absf(outward.y), absf(outward.x))
	var center = face.get_center()
	var offset = tangent * (center.x - 4) - outward * inset
	var size = tangent * face.size.x + outward.abs() * depth
	return {"kind":"box", "center":[offset.x, center.y, offset.y], "size":[size.x, face.size.y, size.y]}

func _init() -> void:
	for outward in ShadowCasterProfile.DIRECTIONS:
		window_frames.append(_frame(outward))
	window_frames.make_read_only()
	for index in P.HALL:
		# Long pieces occupy two neighbouring slots in the runtime texture.
		if index < P.STOVE and index % 2: continue
		var name: String = P.find_key(index).to_lower().replace("_", "-")
		var texture: Texture2D = load("res://asset/structures/interiors/" + name + ".png")
		var image := texture.get_image()
		image.convert(Image.FORMAT_RGBA8)
		assert(image.get_size() == (Vector2i.ONE + Art.other_half(Art.INTERIOR + index)) * TILE)
		_place(image, index)
	# The district drawings vary with the finish. A common physical support
	# per use, like the chests and desks, keeps the light field one byte.
	var atlas = preload("res://core/rendering/settlement_atlas.gd")
	for index in range(P.HALL, P.size()):
		_place(atlas.regional.get_region(atlas.district_tile(index, 0)), index)
	profiles.make_read_only()

func _place(image: Image, index: int) -> void:
	var shape = preload("res://core/rendering/interior_relief.gd").new(image, index)
	if shape.caster: profiles[index] = shape.caster
	_pack(art, image, index)
	_pack(relief, shape.surface, index)

static func _pack(atlas: Image, image: Image, index: int) -> void:
	var region = Rect2i(0, 0, TILE, TILE)
	var at = Vector2i(index % 16, index / 16) * TILE
	atlas.blit_rect(image, region, at)
	if image.get_size() != region.size:
		region.position = image.get_size() - region.size
		atlas.blit_rect(image, region, at + Vector2i(TILE, 0))
