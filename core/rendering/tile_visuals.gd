class_name TileVisuals
extends RefCounted

const SET_PATHS = ["terrain", "path", "floor", "fence", "wall", "shadow"]
const CORNERS = [[0, 1, 3], [2, 1, 5], [6, 3, 7], [8, 5, 7]]
const TERRAIN_CORNERS = [0, 2, 6, 8]
const PLANTS = {11: Rect2(80, 24, 8, 16), 12: Rect2(88, 24, 8, 16), 13: Rect2(96, 24, 8, 8)}
const FARM_TILES = [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]
enum TerrainStyle { STANDALONE, GRASS, WATER, MUD, SAND, WET_SAND }
enum ShadowShape { NONE, BOX, CANOPY, BUSH, FOOTPRINT, SPRITE }
var layers: Array[Dictionary] = []
var texture_size: Vector2
var texture: Texture2D
var valid: bool = true
var registry_fingerprint: String
var _sources = PackedInt32Array()
var _visual_layers = PackedByteArray()
var _terrain_styles = PackedByteArray()
var _terrain_materials = PackedByteArray()
var _connected = PackedByteArray()
var _road_connections = PackedByteArray()
var _bridge_tiles = PackedByteArray()
var _farm_stages = PackedByteArray()
var _farm_lookup: Array = []
var _regions: Dictionary = {}
var _terrain_lookup: Array = []
var _mud_terrain_lookup: Dictionary = {}
var _terrain_blend_lookup: Dictionary = {}
var plant_regions: Dictionary = {}
var animation_regions: Dictionary = {}
var foliage_halo = Vector2i.ONE
var water_frames: Texture2D
var water_color: Color
var _render_profiles = PackedVector3Array()
var _grass_masks: Dictionary = {}
var terrain_surface_mask: Texture2D
var _spatial_bushes = PackedByteArray()
var _shadow_footprints: Dictionary = {}
var _opaque_bottoms: Dictionary = {}

func _init(registry: ContentRegistry = null) -> void:
	if registry == null:
		registry = ContentRegistry.built_in()
	registry_fingerprint = registry.fingerprint()
	texture = load("res://asset/Tiles.png")
	# Compile the authored atlas connectivity into immutable lookup tables once.
	# Worker tasks only read values; they never access engine resources.
	for path in SET_PATHS:
		var tiles: TileSet = load("res://tilesets/" + path + ".tres")
		var definitions: Dictionary = {}
		for i in range(tiles.get_source_count()):
			var id = tiles.get_source_id(i)
			var source: TileSetAtlasSource = tiles.get_source(id)
			var variants: Dictionary = source.get_meta("variants", {})
			var mode: int = source.get_meta("bitmask_mode", -1)
			var lookup: Array = []
			for neighbor_mask in range(512):
				var mask = neighbor_mask
				if mode == 0:
					mask = 0
					for corner in CORNERS:
						var needed = (1 << corner[0]) | (1 << corner[1]) | (1 << corner[2])
						if (neighbor_mask & needed) == needed:
							mask |= 1 << corner[0]
				elif mode == 1:
					for corner in CORNERS:
						var edges = (1 << corner[1]) | (1 << corner[2])
						if (mask & edges) != edges:
							mask &= ~(1 << corner[0])
				var choices: Array = variants.get(mask, variants.get(mask & 186, []) if mode != 0 else [])
				if choices.is_empty():
					choices = [source.get_meta("icon", Vector2i.ZERO)]
				var rects: Array[Rect2] = []
				for atlas in choices:
					rects.append(Rect2(source.get_tile_texture_region(atlas)))
				lookup.append(rects)
			definitions[id] = {"connected": not variants.is_empty(), "lookup": lookup}
		layers.append(definitions)
		if path == "terrain":
			_compile_terrain(tiles)
		elif path == "path":
			var original = texture.get_image()
			original.convert(Image.FORMAT_RGBA8)
			var mud_atlas = MudTerrainAtlas.compile(original, _terrain_lookup, tiles.get_source(TileCatalog.source_for(WorldTypes.Tile.MUD)))
			_mud_terrain_lookup = mud_atlas.lookup
			var blended = TerrainBlendAtlas.compile(mud_atlas.image, _terrain_lookup, _mud_terrain_lookup)
			_terrain_blend_lookup = blended.lookup
			texture = ImageTexture.create_from_image(blended.image)
	_compile_path_overlays()
	_compile_farm_overlays()
	_compile_content(registry)
	_compile_animation_frames()
	texture_size = texture.get_size()
	_compile_receiver_masks()
	_compile_shadow_footprints()
	for region in plant_regions.values():
		foliage_halo.x = maxi(foliage_halo.x, ceili(region.size.x / WorldTypes.CELL_SIZE) - 1)
		foliage_halo.y = maxi(foliage_halo.y, ceili(region.size.y / WorldTypes.CELL_SIZE) - 1)

func _compile_animation_frames() -> void:
	var terrain: Array[Rect2] = []
	for options in _terrain_blend_lookup.values():
		terrain.append_array(options)
	var original = texture.get_image()
	original.convert(Image.FORMAT_RGBA8)
	water_color = original.get_pixel(64, 24)
	var result = EnvironmentAnimationAtlas.compile(original, terrain, _farm_lookup)
	animation_regions = result.lookup
	texture = ImageTexture.create_from_image(result.image)
	water_frames = load("res://asset/animations/water-ripples.png")

func animation_region(region: Rect2) -> Dictionary:
	return animation_regions.get(region, {"region": region, "kind": EnvironmentAnimationAtlas.Kind.STILL, "padding": 0})

func _compile_terrain(tiles: TileSet) -> void:
	# The original shore art describes four land/water corners. Sampling the
	# terrain at those corners also covers water cells and all 16 configurations.
	# Cell-based neighbor masks lacked an authored variant for isolated/thin land.
	var land: TileSetAtlasSource = tiles.get_source(0)
	var water: TileSetAtlasSource = tiles.get_source(1)
	var variants: Dictionary = land.get_meta("variants")
	for corners in range(16):
		var mask = 0
		for corner in range(4):
			if corners & (1 << corner):
				mask |= 1 << TERRAIN_CORNERS[corner]
		var rects: Array[Rect2] = []
		if corners == 0:
			rects.append(Rect2(water.get_tile_texture_region(Vector2i.ZERO)))
		else:
			for atlas in variants[mask]:
				rects.append(Rect2(land.get_tile_texture_region(atlas)))
		_terrain_lookup.append(rects)

func _compile_path_overlays() -> void:
	# The authored roads include a flat grass backing. Remove only that color in
	# runtime copies, letting curves reveal their actual grass or muddy ground.
	# Original atlas coordinates remain intact for terrain and other layers.
	var original = texture.get_image()
	original.convert(Image.FORMAT_RGBA8)
	var grass_color = original.get_pixel(0, 0)
	var replacements = {}
	var images: Array[Image] = []
	var columns = original.get_width() / WorldTypes.CELL_SIZE
	for definition in layers[WorldTypes.Layer.PATH].values():
		for options in definition.lookup:
			for index in range(options.size()):
				var region = Rect2i(options[index])
				if not replacements.has(region):
					var image = original.get_region(region)
					for y in range(8):
						for x in range(8):
							if image.get_pixel(x, y) == grass_color:
								image.set_pixel(x, y, Color.TRANSPARENT)
					var origin = Vector2i((images.size() % columns) * 8, original.get_height() + (images.size() / columns) * 8)
					replacements[region] = Rect2(origin, Vector2i(8, 8))
					images.append(image)
				options[index] = replacements[region]
	var height = original.get_height() + ceili(float(images.size()) / columns) * 8
	var atlas = Image.create(original.get_width(), height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(images.size()):
		atlas.blit_rect(images[index], Rect2i(0, 0, 8, 8), Vector2i((index % columns) * 8, original.get_height() + (index / columns) * 8))
	texture = ImageTexture.create_from_image(atlas)

func _compile_farm_overlays() -> void:
	# Three authored horizontal row stages, each with left/middle/right/single
	# sections. Strip only the flat grass backing in an immutable runtime copy.
	var original = texture.get_image()
	original.convert(Image.FORMAT_RGBA8)
	var grass_color = original.get_pixel(0, 0)
	var height = original.get_height()
	var atlas = Image.create(original.get_width(), height + 24, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for stage in range(3):
		var sections: Array[Rect2] = []
		for section in range(4):
			var source = Rect2i(80 + section * 8, stage * 8, 8, 8)
			var pixels = original.get_region(source)
			for y in range(8):
				for x in range(8):
					if pixels.get_pixel(x, y) == grass_color:
						pixels.set_pixel(x, y, Color.TRANSPARENT)
			var target = Vector2i(section * 8, height + stage * 8)
			atlas.blit_rect(pixels, Rect2i(0, 0, 8, 8), target)
			sections.append(Rect2(target, Vector2i(8, 8)))
		_farm_lookup.append(sections)
	texture = ImageTexture.create_from_image(atlas)

func _compile_content(registry: ContentRegistry) -> void:
	var origins = {}
	var images = {}
	var width = int(texture.get_width())
	var height = int(texture.get_height())
	var pixels = width * height
	for id in registry.asset_ids():
		var image = Image.new()
		var bytes = registry.asset_bytes(id)
		var error = image.load_png_from_buffer(bytes) if String(id).ends_with(".png") else image.load_svg_from_buffer(bytes)
		if error != OK or image.is_empty():
			valid = false
			return
		pixels += image.get_width() * image.get_height()
		if pixels > 2048 * 4096:
			valid = false
			return
		images[id] = image
	if not images.is_empty():
		# Pack shelves in two dimensions so hundreds of tiny mod sprites do not
		# exhaust atlas height. Ordering is deterministic, including equal sizes.
		var keys = images.keys()
		keys.sort_custom(func(a: String, b: String):
			var first: Image = images[a]
			var second: Image = images[b]
			if first.get_height() != second.get_height():
				return first.get_height() > second.get_height()
			return a < b)
		var x = 0
		var y = height
		var row_height = 0
		for id in keys:
			var image: Image = images[id]
			if x + image.get_width() > 2048:
				x = 0
				y += row_height
				row_height = 0
			origins[id] = Vector2(x, y)
			x += image.get_width()
			row_height = maxi(row_height, image.get_height())
			width = maxi(width, x)
			height = y + row_height
			if height > 4096:
				valid = false
				return
		var atlas = Image.create(width, height, false, Image.FORMAT_RGBA8)
		atlas.fill(Color.TRANSPARENT)
		var base = texture.get_image()
		base.convert(Image.FORMAT_RGBA8)
		atlas.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
		for id in images:
			var image: Image = images[id]
			image.convert(Image.FORMAT_RGBA8)
			atlas.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(origins[id]))
		texture = ImageTexture.create_from_image(atlas)
	_sources.resize(registry.count())
	_visual_layers.resize(registry.count())
	_terrain_styles.resize(registry.count())
	_terrain_materials.resize(registry.count())
	_terrain_materials.fill(TerrainBlendAtlas.Surface.GRASS)
	_connected.resize(registry.count())
	_road_connections.resize(registry.count())
	_bridge_tiles.resize(registry.count())
	_farm_stages.resize(registry.count())
	_render_profiles.resize(registry.count())
	_spatial_bushes.resize(registry.count())
	for tile in range(registry.count()):
		var definition = registry.definition(tile)
		var layer = int(definition.layer)
		var visual: Dictionary = definition.visual
		var profile = Vector3(1, 5, 0) if layer == WorldTypes.Layer.WALL else Vector3.ZERO
		if layer == WorldTypes.Layer.FENCE:
			profile = Vector3(ShadowShape.FOOTPRINT, 3, 0)
		elif layer == WorldTypes.Layer.PLANT:
			var sprite_height = float(visual.region[3]) if visual.has("region") else 8.0
			profile = Vector3(ShadowShape.SPRITE, clampf(sprite_height - 2.0, 2.0, 24.0), 0)
		var base_id = registry.resolve(visual.get("base", ""))
		if base_id == WorldTypes.Tile.LAND:
			profile.z = 0.9
		elif base_id == WorldTypes.Tile.TREE:
			profile = Vector3(2, 12, 0)
		elif base_id == WorldTypes.Tile.BUSH:
			profile = Vector3(ShadowShape.BUSH, 7, 0)
			_spatial_bushes[tile] = 1
		elif base_id == WorldTypes.Tile.DEAD_TREE:
			profile = Vector3(ShadowShape.SPRITE, 12, 0)
		elif base_id == WorldTypes.Tile.YOUNG_CROPS:
			profile = Vector3(ShadowShape.SPRITE, 2, 0)
		elif base_id == WorldTypes.Tile.RIPE_CROPS:
			profile = Vector3(ShadowShape.SPRITE, 3, 0)
		var settings: Dictionary = definition.get("rendering", {})
		if settings.has("grass_density"):
			profile.z = float(settings.grass_density)
		if settings.has("shadow_height"):
			profile.y = float(settings.shadow_height)
		if settings.has("shadow_shape"):
			profile.x = ["none", "box", "canopy", "bush", "footprint", "sprite"].find(settings.shadow_shape)
		_render_profiles[tile] = profile
		if visual.has("base"):
			_sources[tile] = TileCatalog.source_for(base_id)
			_visual_layers[tile] = TileCatalog.visual_layer_for(base_id)
			if base_id in FARM_TILES:
				var stage = FARM_TILES.find(base_id)
				_farm_stages[tile] = stage + 1
				_connected[tile] = 1
				if layer == WorldTypes.Layer.PLANT:
					plant_regions[tile] = _farm_lookup[stage][3]
				continue
			if layer == WorldTypes.Layer.PATH and base_id in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD, WorldTypes.Tile.BRIDGE]:
				_road_connections[tile] = 1
			if base_id == WorldTypes.Tile.BRIDGE:
				_bridge_tiles[tile] = 1
				_connected[tile] = 1
				continue
			if layer == WorldTypes.Layer.TERRAIN:
				match base_id:
					WorldTypes.Tile.LAND: _terrain_styles[tile] = TerrainStyle.GRASS
					WorldTypes.Tile.WATER:
						_terrain_styles[tile] = TerrainStyle.WATER
						_terrain_materials[tile] = TerrainBlendAtlas.Surface.WATER
					WorldTypes.Tile.MUD:
						_terrain_styles[tile] = TerrainStyle.MUD
						_terrain_materials[tile] = TerrainBlendAtlas.Surface.MUD
					WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND:
						var wet = base_id == WorldTypes.Tile.WET_SAND
						_terrain_styles[tile] = TerrainStyle.WET_SAND if wet else TerrainStyle.SAND
						var material = TerrainBlendAtlas.Surface.WET_SAND if wet else TerrainBlendAtlas.Surface.SAND
						_terrain_materials[tile] = material
						_regions[tile] = _terrain_blend_lookup[TerrainBlendAtlas.key(material, material, material, material)][0]
						_connected[tile] = 1
						continue
			if layer == 5:
				plant_regions[tile] = PLANTS[base_id]
			else:
				_connected[tile] = int(layers[_visual_layers[tile]][_sources[tile]].connected)
		else:
			var values: Array = visual.region
			var rect = Rect2(values[0], values[1], values[2], values[3])
			var image: Image = images[visual.texture]
			if not Rect2(Vector2.ZERO, image.get_size()).encloses(rect):
				valid = false
				return
			rect.position += origins[visual.texture]
			_sources[tile] = -1
			_regions[tile] = rect
			if layer == 5:
				plant_regions[tile] = rect

func shadow_profile(tile: int) -> Vector2:
	if not has_tile(tile):
		return Vector2.ZERO
	var profile = _render_profiles[tile]
	return Vector2(profile.x, profile.y)

func grass_density(tile: int) -> float:
	return _render_profiles[tile].z if has_tile(tile) else 0.0

func spatial_bush(tile: int) -> bool:
	return has_tile(tile) and _spatial_bushes[tile] != 0

func shadow_footprint(region: Rect2) -> Array:
	return _shadow_footprints.get(region, [])

func sprite_bottom_margin(region: Rect2) -> float:
	return region.size.y - _opaque_bottoms.get(region, region.size.y)

func _compile_shadow_footprints() -> void:
	# Merge solid atlas texels into rectangles once. Fence rails/posts retain
	# their actual footprint instead of casting a solid eight-pixel wall.
	var regions = {}
	for layer in [WorldTypes.Layer.FENCE, WorldTypes.Layer.WALL]:
		for definition in layers[layer].values():
			for options in definition.lookup:
				for region in options:
					regions[region] = true
	for tile in _regions:
		regions[_regions[tile]] = true
	for region in plant_regions.values():
		regions[region] = true
	for sections in _farm_lookup:
		for region in sections:
			regions[region] = true
	var image = texture.get_image()
	var ground = image.get_pixel(0, 0)
	for region: Rect2 in regions:
		var rectangles: Array[Rect2i] = []
		var previous = {}
		var opaque_bottom = 0
		for y in range(int(region.size.y)):
			var row = {}
			var x = 0
			while x < int(region.size.x):
				var pixel = image.get_pixel(int(region.position.x) + x, int(region.position.y) + y)
				if pixel.a >= 0.5:
					opaque_bottom = y + 1
				if pixel.a < 0.5 or pixel == ground:
					x += 1
					continue
				var start = x
				while x < int(region.size.x):
					pixel = image.get_pixel(int(region.position.x) + x, int(region.position.y) + y)
					if pixel.a < 0.5 or pixel == ground:
						break
					x += 1
				var key = Vector2i(start, x - start)
				if previous.has(key):
					var index: int = previous[key]
					var rect = rectangles[index]
					rect.size.y += 1
					rectangles[index] = rect
					row[key] = index
				else:
					row[key] = rectangles.size()
					rectangles.append(Rect2i(start, y, x - start, 1))
			previous = row
		_shadow_footprints[region] = rectangles
		_opaque_bottoms[region] = opaque_bottom

func _compile_receiver_masks() -> void:
	var regions: Array[Rect2] = []
	for options in _terrain_blend_lookup.values():
		regions.append_array(options)
	var image = texture.get_image()
	# One packed mask: R marks meadow receivers, G marks flat natural mud.
	# Regions are canonical terrain only, so identical colours in a mod sprite,
	# road, farm bed or floor cannot accidentally inherit surface treatments.
	var surface = Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RG8)
	surface.fill(Color.BLACK)
	var grass = image.get_pixel(0, 0)
	var material = TerrainBlendAtlas.Surface.MUD
	var mud_region: Rect2 = _terrain_blend_lookup[TerrainBlendAtlas.key(material, material, material, material)][0]
	var mud = image.get_pixel(int(mud_region.position.x), int(mud_region.position.y))
	var blade_colors: Array[int] = []
	var poses: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/animations/foliage-poses.json"))
	for color in poses.grass.blade_colors:
		blade_colors.append(Color(color).to_rgba32())
	for region in regions:
		if _grass_masks.has(region):
			continue
		var mask = PackedByteArray()
		mask.resize(64)
		for y in range(8):
			for x in range(8):
				var pixel = image.get_pixel(int(region.position.x) + x, int(region.position.y) + y)
				mask[y * 8 + x] = 255 if pixel == grass or pixel.to_rgba32() in blade_colors else 0
		_grass_masks[region] = mask
		var animation = animation_region(region)
		var regions_to_mark: Array[Rect2] = [region]
		if animation.kind != EnvironmentAnimationAtlas.Kind.STILL:
			# Spatial ground samples the rest pose; fallback grass cycles all eight.
			for frame in range(EnvironmentAnimationAtlas.FRAMES):
				regions_to_mark.append(Rect2(animation.region.position + Vector2(0, frame * 8), Vector2(8, 8)))
		for target in regions_to_mark:
			for y in range(8):
				for x in range(8):
					var point = Vector2i(target.position) + Vector2i(x, y)
					var pixel = image.get_pixelv(point)
					var meadow = pixel == grass or pixel.to_rgba32() in blade_colors
					surface.set_pixelv(point, Color(float(meadow), float(pixel == mud), 0))
	terrain_surface_mask = ImageTexture.create_from_image(surface)

func grass_mask(region: Rect2) -> PackedByteArray:
	return _grass_masks[region]

func has_tile(tile: int) -> bool:
	return tile >= 0 and tile < _sources.size()

func tile_connects(tile: int) -> bool:
	return _connected[tile] != 0

func tiles_connect(tile: int, other: int) -> bool:
	if not has_tile(other):
		return false
	if is_farm_row(tile):
		return is_farm_row(other)
	if is_bridge(tile):
		# Bridge end sections meet roads on land, but only other deck cells
		# determine the span's direction and its two authored abutment sprites.
		return is_bridge(other)
	return tile == other or (_road_connections[tile] != 0 and _road_connections[other] != 0)

func is_bridge(tile: int) -> bool:
	return has_tile(tile) and _bridge_tiles[tile] != 0

func is_farm_row(tile: int) -> bool:
	return has_tile(tile) and _farm_stages[tile] != 0

func uses_terrain_corners(tile: int) -> bool:
	return has_tile(tile) and _terrain_styles[tile] != TerrainStyle.STANDALONE

func terrain_is_land(tile: int) -> bool:
	# Standalone mod terrain keeps its own cell artwork over the base landscape.
	return has_tile(tile) and _terrain_styles[tile] != TerrainStyle.WATER

func terrain_is_mud(tile: int) -> bool:
	return has_tile(tile) and _terrain_styles[tile] == TerrainStyle.MUD

func terrain_material(tile: int) -> int:
	return _terrain_materials[tile] if has_tile(tile) else TerrainBlendAtlas.Surface.WATER

func terrain_key(a: int, b: int, c: int, d: int) -> int:
	return TerrainBlendAtlas.key(terrain_material(a), terrain_material(b), terrain_material(c), terrain_material(d))

func material_region(key: int, position: Vector2i) -> Rect2:
	var options: Array = _terrain_blend_lookup[key]
	return options[_variant(position, options.size())]

func terrain_region(corners: int, position: Vector2i, mud_corners: int = 0) -> Rect2:
	mud_corners &= corners
	var options: Array = _mud_terrain_lookup[corners | (mud_corners << 4)] if mud_corners else _terrain_lookup[corners]
	return options[_variant(position, options.size())]

func tile_region(tile: int, _layer: int, mask: int, position: Vector2i) -> Rect2:
	if is_farm_row(tile):
		var section = 1 if mask & 8 and mask & 32 else (0 if mask & 32 else (2 if mask & 8 else 3))
		return _farm_lookup[_farm_stages[tile] - 1][section]
	if is_bridge(tile):
		if mask & (8 | 32):
			var x = 136 if mask & 8 and mask & 32 else (128 if mask & 32 else 144)
			return Rect2(x, 32, 8, 16)
		if mask & (2 | 128):
			var y = 40 if mask & 2 and mask & 128 else (32 if mask & 128 else 48)
			return Rect2(152, y, 8, 8)
		return Rect2(136, 32, 8, 16)
	return _regions[tile] if _regions.has(tile) else region(_visual_layers[tile], _sources[tile], mask, position)

func region(layer: int, source: int, mask: int, position: Vector2i) -> Rect2:
	var options: Array = layers[layer][source].lookup[mask]
	return options[_variant(position, options.size())]

func _variant(position: Vector2i, count: int) -> int:
	if count == 1:
		return 0
	# Mix both coordinates before weighted selection; Vector2i's general hash
	# modulo a small variant count produces visible repeating grass patterns.
	var value: int = (position.x ^ (position.y * 65537)) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return (value ^ (value >> 16)) % count
