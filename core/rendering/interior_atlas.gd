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

func _init() -> void:
	for index in P.size():
		# Long pieces occupy two neighbouring slots in the runtime texture.
		if index < P.STOVE and index % 2: continue
		var name: String = P.find_key(index).to_lower().replace("_", "-")
		var texture: Texture2D = load("res://asset/structures/interiors/" + name + ".png")
		var image := texture.get_image()
		image.convert(Image.FORMAT_RGBA8)
		assert(image.get_size() == (Vector2i.ONE + Art.other_half(Art.INTERIOR + index)) * TILE)
		_place(image, index)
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
