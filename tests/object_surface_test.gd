extends SceneTree

var failures = 0
var checked_texels = 0

class ReusedProfile extends ContentCatalog:
	func shadow_profiles() -> Dictionary:
		var profiles = super.shadow_profiles().duplicate(true)
		profiles["test:beam"] = profiles["core:fence"]
		profiles["test:shrub"] = profiles["core:bush"]
		return profiles
	func visual_for(tile: int) -> Dictionary:
		var visual = super.visual_for(tile).duplicate(true)
		if tile in [WorldTypes.Tile.FENCE, WorldTypes.Tile.WALL]:
			visual.shadow = "test:beam"
		elif tile == WorldTypes.Tile.BUSH:
			visual.shadow = "test:shrub"
		return visual

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("OBJECT_SURFACE: " + message)

func normal_at(image: Image, point: Vector2i) -> Vector3:
	var color = image.get_pixelv(point)
	return Vector3(color.r, color.g, color.b) * 2.0 - Vector3.ONE

func inspect(albedo: Image, normals: Image, region: Rect2i, original: Image, source: Vector2i) -> void:
	for y in range(region.size.y):
		for x in range(region.size.x):
			var offset = Vector2i(x, y)
			var point = region.position + offset
			var pixel = albedo.get_pixelv(point)
			check(pixel.a == original.get_pixelv(source + offset).a, "native silhouette and alpha remain unchanged")
			check((normals.get_pixelv(point).a > 0.0) == (pixel.a > 0.5), "geometry covers the complete opaque drawing only")
			if pixel.a > 0.5:
				check(pixel == original.get_pixelv(source + offset), "shading geometry leaves every painted colour and outline intact")
				check(absf(normal_at(normals, point).length() - 1.0) < 0.015, "quantized normals are finite unit vectors")
				checked_texels += 1

func regions(visuals: TileVisuals, tile: int) -> Array:
	var visual = ContentCatalog.built_in().visual_for(tile)
	var result = {}
	for options in visuals.layers[visual.atlas_layer][visual.source].lookup:
		for region in options:
			result[Rect2i(region)] = true
	return result.keys()

func _initialize() -> void:
	var visuals = TileVisuals.new()
	var albedo = visuals.texture.get_image()
	var normals = visuals.object_normals.get_image()
	check(normals.get_size() == albedo.get_size() and normals.get_format() == Image.FORMAT_RGBA8, "one native normal texel corresponds to each albedo texel")
	var shrubs = ShrubMeshBuilder.build_atlas()
	inspect(visuals.shrub_texture.get_image(), visuals.shrub_normals.get_image(), Rect2i(Vector2i.ZERO, shrubs.get_size()), shrubs, Vector2i.ZERO)
	var original: Image = load("res://asset/Tiles.png").get_image()
	for rect: Rect2i in regions(visuals, WorldTypes.Tile.FENCE):
		inspect(albedo, normals, rect, original, rect.position)
	check(not visuals.plant_regions.has(WorldTypes.Tile.DEAD_TREE) and not visuals.shadow_profile(WorldTypes.Tile.DEAD_TREE).casts_shadow(),
		"retired bare dead-tree art has no visible surface or shadow profile")
	for tile in [WorldTypes.Tile.WALL, WorldTypes.Tile.CLEAN_FLOOR]:
		for rect: Rect2i in regions(visuals, tile):
			for y in range(rect.size.y):
				for x in range(rect.size.x):
					var point = rect.position + Vector2i(x, y)
					check(albedo.get_pixelv(point) == original.get_pixelv(point) and normals.get_pixelv(point).a == 0.0, "walls and flat ground keep their authored pixels and existing lighting path")
	for tile in [WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
		var visual = ContentCatalog.built_in().visual_for(tile)
		var name = "young" if visual.row_stage == 1 else "ripe"
		var sheet: Image = load(EnvironmentAnimationAtlas.ART + name + "-crops-wind.png").get_image()
		var before = checked_texels
		var sections = visuals._farm_lookup[visual.row_stage]
		for index in sections.size():
			var region = Rect2i(visuals.animation_region(sections[index]).region)
			check(region.size.y == WorldTypes.CELL_PIXELS, "only the planted pose occupies the runtime atlas")
			inspect(albedo, normals, region, sheet, Vector2i(index * region.size.x, 0))
		check(checked_texels - before > 50, "both crop stages have geometry on their planted leaves")
	var reused = TileVisuals.new(ReusedProfile.new())
	for rect: Rect2i in regions(reused, WorldTypes.Tile.WALL):
		check(reused.object_normals.get_image().get_region(rect).get_used_rect().has_area() == false, "semantic wall opt-out survives reuse of an object shadow profile")
	check(reused.object_normals.get_image().get_region(regions(reused, WorldTypes.Tile.FENCE)[0]).get_used_rect().has_area(), "new objects can reuse beam geometry without shader or builder changes")
	check(reused.shrub_texture.get_image().get_data() == visuals.shrub_texture.get_image().get_data(), "compound shrub presets keep leaf materials even when their solid base is listed first")
	print("OBJECT_SURFACE_RESULT: ", "PASS" if failures == 0 else "FAIL", "; texels=", checked_texels)
	quit(0 if failures == 0 else 1)
