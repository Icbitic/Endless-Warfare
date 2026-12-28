extends SceneTree

var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("CONTENT: " + message)

func _initialize() -> void:
	var catalog = ContentCatalog.built_in()
	check(ClusterKernel.content_fingerprint() == catalog.fingerprint(), "loaded native runtime matches the Godot content contract")
	check(catalog.count() == WorldTypes.Tile.size(), "all compiled handles have definitions")
	check(BuiltinContent.RECORDS.is_read_only() and BuiltinContent.IDS.is_read_only(), "shared tables are immutable")
	for tile in range(catalog.count()):
		check(catalog.resolve(catalog.id_for(tile)) == tile, "content ID round trip")
		check(catalog.visual_for(tile).is_read_only(), "visual profiles cannot be mutated by clients or workers")
	check(not catalog.is_valid(-1) and not catalog.is_valid(catalog.count()) and catalog.resolve("missing:tile") == -1, "unknown content fails closed")
	check(not catalog.has_flag(-1, ContentCatalog.Flag.LAND) and catalog.layer_for(-1) == -1, "invalid handles cannot acquire gameplay flags")
	check(catalog.has_flag(WorldTypes.Tile.SAND, ContentCatalog.Flag.GENTLE_SHORE) and catalog.has_flag(WorldTypes.Tile.SAND, ContentCatalog.Flag.LAND), "sand declares gentle land explicitly")
	check(not catalog.has_flag(WorldTypes.Tile.WATER, ContentCatalog.Flag.LAND) and catalog.has_flag(WorldTypes.Tile.WATER, ContentCatalog.Flag.SUPPORTS_BRIDGES), "water declares bridge support")
	check(catalog.has_flag(WorldTypes.Tile.BRIDGE, ContentCatalog.Flag.SPANS_WATER) and catalog.has_flag(WorldTypes.Tile.WALL, ContentCatalog.Flag.CLEARS_OVERLAYS), "construction rules are explicit capabilities")
	var visuals = TileVisuals.new(catalog)
	var bush = visuals.shadow_profile(WorldTypes.Tile.BUSH)
	check(bush.anchor == Vector2(4, 8) and bush.shrub_width == Vector2(16, 16) and is_equal_approx(bush.shrub_height, 16 * FoliageChunkBuilder.HEIGHT_SCALE), "sixteen-pixel bushes overhang one logical cell and keep its bottom-centre root")
	var art: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/bushes.json"))
	var atlas = visuals.shrub_texture.get_image()
	check(visuals.shrub_variant_count == art.sprites.size() and atlas.get_height() == 16, "bush manifest defines all native sixteen-pixel variants")
	var changed_coverage = 0
	var changed_colors = 0
	for index in range(art.sprites.size()):
		var texture: Texture2D = load(art.sprites[index])
		var original = texture.get_image()
		var bounds = original.get_used_rect()
		var destination = Vector2i((16 - bounds.size.x) / 2, 16 - bounds.size.y)
		for y in range(bounds.size.y):
			for x in range(bounds.size.x):
				var source = original.get_pixelv(bounds.position + Vector2i(x, y))
				var painted = atlas.get_pixelv(Vector2i(index * 16, 0) + destination + Vector2i(x, y))
				changed_coverage += int(painted.a != source.a)
				changed_colors += int(painted != source)
		# A bramble has two feet with a gap at the pivot. Its silhouette
		# should straddle the anchor without filling that gap with new paint.
		var base = atlas.get_region(Rect2i(index * 16,15,16,1)).get_used_rect()
		check(base.has_area() and base.position.x <= 8 and base.end.x >= 8, "shrub contacts the ground across its anchor")
	check(changed_coverage == 0 and changed_colors == 0, "bush atlas preserves every native colour and alpha texel")
	check(visuals.tiles_connect(WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD) and visuals.tiles_connect(WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.BRIDGE), "declared road groups connect across content IDs")
	check(not visuals.tiles_connect(WorldTypes.Tile.BRIDGE, WorldTypes.Tile.DIRT_ROAD) and visuals.tiles_connect(WorldTypes.Tile.BRIDGE, WorldTypes.Tile.BRIDGE), "bridge direction comes from decks, not connecting roads")
	check(visuals.tiles_connect(WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.TILLED_SOIL) and not visuals.tiles_connect(WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.DIRT_ROAD), "farm stages share a separate connection group")
	check(visuals.terrain_is_land(WorldTypes.Tile.MUD) and not visuals.terrain_is_land(WorldTypes.Tile.TREE), "rendering uses semantic land flags")
	check(visuals.mesh_preset(WorldTypes.Tile.TREE) == "woodland:tree" and not visuals.plant_regions.has(WorldTypes.Tile.TREE) and is_equal_approx(visuals.grass_density(WorldTypes.Tile.LAND), 0.9), "authored presentation profiles survive compilation")
	check(catalog.shadow_profiles().is_read_only() and catalog.shadow_profiles()["core:fence"].parts.is_read_only(), "asset shadow definitions are immutable compiled content")
	print("CONTENT_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
