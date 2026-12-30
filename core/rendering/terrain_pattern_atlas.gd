class_name TerrainPatternAtlas
extends RefCounted

# Native colour and categorical masks share a nearest-sampled texture. They
# occupy disjoint rectangles, so the meadow adds no terrain/water sampler.
const BED_SIZE = Vector2i(144, 144)
const MEADOW_SIZE = Vector2i(256, 256)
const MEADOW_ORIGIN = Vector2i(0, 144)
const SAND_ORIGIN = Vector2i(0, 400)

const INTERIOR_ORIGIN = Vector2i(0, 656)

static func compile(seabed: Image, meadow: Image, sand: Image, interiors: RefCounted,
		fractures: Array[Image]) -> Image:
	assert(seabed.get_size() == BED_SIZE and meadow.get_size() == MEADOW_SIZE and sand.get_size() == MEADOW_SIZE)
	var settlement = preload("res://core/rendering/settlement_atlas.gd")
	assert(INTERIOR_ORIGIN.y + 2 * interiors.art.get_height() == settlement.REGIONAL_ORIGIN.y)
	var height = settlement.REGIONAL_ORIGIN.y + settlement.regional.get_height() + 16
	var atlas = Image.create(MEADOW_SIZE.x, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	for entry in [[seabed, Vector2i.ZERO], [meadow, MEADOW_ORIGIN], [sand, SAND_ORIGIN]]:
		var image: Image = entry[0].duplicate()
		image.convert(Image.FORMAT_RGBA8)
		atlas.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), entry[1])
	settlement.paint(atlas)
	settlement.paint_wear(atlas, fractures)
	var kit = Rect2i(Vector2i.ZERO, interiors.art.get_size())
	atlas.blit_rect(interiors.art, kit, INTERIOR_ORIGIN)
	atlas.blit_rect(interiors.relief, kit, INTERIOR_ORIGIN + Vector2i(0, kit.size.y))
	return atlas
