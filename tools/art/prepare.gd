extends SceneTree

# Save only the engine resources whose inputs changed. This never writes
# textures or Aseprite documents. The export command publishes both files
# only after the entire headless run succeeds.
const MeshResources = preload("res://tools/art/mesh_resources.gd")
const TerrainArt = preload("res://core/rendering/temperate_terrain_atlas.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0]
	if args[1] != "-":
		var mesh := MeshResources.new().resource(args[1])
		if ResourceSaver.save(mesh, out.path_join("mesh-catalog.res"), ResourceSaver.FLAG_COMPRESS) != OK:
			quit(1)
			return
	if args[2] != "-":
		if ResourceSaver.save(_terrain(), out.path_join("temperate-atlas.res"), ResourceSaver.FLAG_COMPRESS) != OK:
			quit(1)
			return
	print("ART_RESOURCES_OK")
	quit()

static func _terrain() -> TemperateTerrainAtlas:
	var hashes := PackedStringArray()
	for path in TerrainArt.INPUTS:
		hashes.append(FileAccess.get_sha256(path))
	var original = load("res://asset/Tiles.png").get_image()
	original.convert(Image.FORMAT_RGBA8)
	var paths: TileSet = load("res://tilesets/path.tres")
	var mud: TileSetAtlasSource = paths.get_source(TerrainArt.MUD_SOURCE)
	var soil = original.get_region(mud.get_tile_texture_region(mud.get_meta("variants")[325][0]))
	var borders = TerrainTransitionMasks.from_atlas(original, mud, original.get_pixelv(TerrainBlendAtlas.GRASS_KEY), soil.get_pixel(0, 0))
	var baked = TerrainArt.build(original, TerrainArt.shore_regions(load("res://tilesets/terrain.tres")), borders, soil)
	baked.fingerprints = hashes
	assert(baked.image != null and baked.blended_lookup.size() == 1296)
	return baked
