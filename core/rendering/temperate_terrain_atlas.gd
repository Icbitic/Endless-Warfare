class_name TemperateTerrainAtlas
extends Resource

# The built-in terrain family is fixed across worlds and registries. Each
# visual instance reads shared lookup tables and makes its own overlay texture.
const PATH = "res://asset/terrain/temperate-atlas.res"
const MUD_SOURCE = 3
const INPUTS = ["res://asset/Tiles.png", "res://asset/terrain/beach-sand.png",
	"res://tilesets/terrain.tres", "res://tilesets/path.tres",
	"res://core/rendering/temperate_terrain_atlas.gd", "res://core/rendering/terrain_blend_atlas.gd",
	"res://core/rendering/terrain_overlay_atlas.gd", "res://core/rendering/terrain_transition_masks.gd"]

@export var fingerprints: PackedStringArray
@export var image: Image
@export var mud_lookup: Dictionary
@export var blended_lookup: Dictionary
@export var receivers: Dictionary
@export var faces: Dictionary

static func shore_regions(tiles: TileSet) -> Array:
	var land: TileSetAtlasSource = tiles.get_source(0)
	var water: TileSetAtlasSource = tiles.get_source(1)
	var variants: Dictionary = land.get_meta("variants")
	var shores: Array = []
	for corners in range(16):
		var mask = 0
		for corner in range(4):
			if corners & (1 << corner):
				mask |= 1 << TerrainTransitionMasks.CORNER_BITS[corner]
		var rects: Array[Rect2] = []
		if corners == 0:
			rects.append(Rect2(water.get_tile_texture_region(Vector2i.ZERO)))
		else:
			for atlas in variants[mask]:
				rects.append(Rect2(land.get_tile_texture_region(atlas)))
		shores.append(rects)
	return shores

static func build(original: Image, shores: Array, borders: TerrainTransitionMasks, soil: Image) -> TemperateTerrainAtlas:
	var result = TemperateTerrainAtlas.new()
	var overlay = TerrainOverlayAtlas.compile(original, shores, borders, soil, borders.palette)
	var blended = TerrainBlendAtlas.compile(overlay.image, shores, overlay.lookup, borders)
	result.image = blended.image
	result.mud_lookup = overlay.lookup
	result.blended_lookup = blended.lookup
	result.receivers = blended.receivers
	result.faces = blended.bank_faces
	return result
