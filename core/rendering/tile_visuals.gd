class_name TileVisuals
extends RefCounted

const SettlementArt = preload("res://core/world/settlement_art.gd")
const TerrainArt = preload("res://core/rendering/temperate_terrain_atlas.gd")
const SET_PATHS = ["terrain", "path", "floor", "fence", "wall"]
const CORNERS = [[0, 1, 3], [2, 1, 5], [6, 3, 7], [8, 5, 7]]
const TERRAIN_CORNERS = [0, 2, 6, 8]
var layers: Array[Dictionary] = []
var texture_size: Vector2
var texture: Texture2D
var valid: bool = true
var registry_fingerprint: String
var _sources = PackedInt32Array()
var _visual_layers = PackedByteArray()
var _terrain_materials = PackedByteArray()
var _connected = PackedByteArray()
var _connection_groups = PackedInt64Array()
var _connection_targets = PackedInt64Array()
var _terrain_land = PackedByteArray()
var _bridge_tiles = PackedByteArray()
var _farm_stages = PackedByteArray()
var _farm_lookup: Array = []
var _regions: Dictionary = {}
var _terrain_lookup: Array = []
var _mud_terrain_lookup: Dictionary = {}
var _terrain_blend_lookup: Dictionary = {}
var _uniform_terrain = PackedInt32Array()
var _shore_receivers: Dictionary = {}
var _bank_faces: Dictionary = {}
var plant_regions: Dictionary = {}
var animation_regions: Dictionary = {}
var foliage_halo = Vector2i.ONE
var water_color: Color
var water_noise: Texture2D
var seabed_atlas: Texture2D
var _grass_densities = PackedFloat32Array()
var _shadow_profiles: Array[ShadowCasterProfile] = []
var shadow_layers = PackedInt32Array()
var _grass_masks: Dictionary = {}
var grass_tiles = PackedInt32Array()
var terrain_surface_mask: Texture2D
var terrain_patterns: Texture2D
var interiors: RefCounted
var terrain_transitions: TerrainTransitionMasks
var ground_transitions: TerrainTransitionMasks
var floor_overlays = FloorOverlayAtlas.new()
var meadow_pattern: MeadowPattern
var meadow_coordinates: Texture2D
var empty_contact: Texture2D
var _spatial_bushes = PackedByteArray()
var shrub_texture: Texture2D
var shrub_variant_count: int
var object_normals: Texture2D
var shrub_normals: Texture2D
var _opaque_bottoms: Dictionary = {}
var mesh_objects: MeshObjectLibrary
var mesh_layers = PackedInt32Array()
var _mesh_presets: Array[String] = []

func _init(registry: ContentCatalog = null) -> void:
	if registry == null:
		registry = ContentCatalog.built_in()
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
			definitions[id] = {"connected": not variants.is_empty(), "lookup": lookup, "periods": source.get_meta("variant_periods", {})}
		layers.append(definitions)
		if path == "terrain":
			_terrain_lookup = TerrainArt.shore_regions(tiles)
			seabed_atlas = SeabedTiles.texture()
		elif path == "path":
			var original = texture.get_image()
			original.convert(Image.FORMAT_RGBA8)
			var source: TileSetAtlasSource = tiles.get_source(registry.source_for(WorldTypes.Tile.MUD))
			var variants: Dictionary = source.get_meta("variants")
			var soil = original.get_region(source.get_tile_texture_region(variants[325][0]))
			var borders = TerrainTransitionMasks.from_atlas(original, source, original.get_pixelv(TerrainBlendAtlas.GRASS_KEY), soil.get_pixel(0, 0))
			terrain_transitions = borders
			ground_transitions = borders.for_ground()
			var baked: TemperateTerrainAtlas
			if registry.source_for(WorldTypes.Tile.MUD) == TerrainArt.MUD_SOURCE:
				baked = load(TerrainArt.PATH)
			else:
				baked = TerrainArt.build(original, _terrain_lookup, borders, soil)
			if baked == null:
				push_error("Temperate terrain atlas is missing. Run python3 tools/export_art.py.")
				valid = false
				return
			_mud_terrain_lookup = baked.mud_lookup
			_terrain_blend_lookup = baked.blended_lookup
			_shore_receivers = baked.receivers
			_bank_faces = baked.faces
			texture = ImageTexture.create_from_image(baked.image)
	_index_farm_rows()
	mesh_objects = MeshObjectLibrary.new()
	if not mesh_objects.valid:
		valid = false
		return
	_compile_content(registry)
	_compile_floor_overlays(registry)
	var shrubs = mesh_objects.shrub_atlas
	shrub_texture = ImageTexture.create_from_image(shrubs)
	shrub_variant_count = shrubs.get_width() / shrubs.get_height()
	_compile_animation_frames()
	texture_size = texture.get_size()
	var albedo = texture.get_image()
	var surfaces = ObjectSurfaceAtlas.compile(albedo, shrubs, registry, self)
	object_normals = ImageTexture.create_from_image(surfaces.normals)
	shrub_normals = ImageTexture.create_from_image(surfaces.shrub_normals)
	var meadow = preload("res://asset/terrain/meadow.png").get_image()
	meadow_coordinates = preload("res://asset/terrain/meadow-coordinates.png")
	meadow_pattern = MeadowPattern.new(meadow, meadow_coordinates.get_image())
	interiors = preload("res://core/rendering/interior_atlas.gd").new()
	var fractures: Array[Image] = []
	for tile in [WorldTypes.Tile.CRACKED_FLOOR, WorldTypes.Tile.CRACKED_FLOOR2]:
		var at = tile_region(tile, WorldTypes.Layer.FLOOR, 0, Vector2i.ZERO)
		fractures.append(albedo.get_region(Rect2i(at)))
	terrain_patterns = ImageTexture.create_from_image(TerrainPatternAtlas.compile(seabed_atlas.get_image(),
		meadow, SandSurfaceTexture.texture().get_image(), interiors, fractures))
	empty_contact = ImageTexture.create_from_image(Image.create(ContactOcclusion.FIELD_SIZE, ContactOcclusion.FIELD_HEIGHT, false, Image.FORMAT_R8))
	_build_receiver_masks(albedo)
	_compile_sprite_bottoms()
	for region in plant_regions.values():
		var animation = animation_region(region)
		var size: Vector2 = animation.region.size / WorldTypes.PIXELS_PER_UNIT
		var side = maxf(animation.padding / WorldTypes.PIXELS_PER_UNIT, size.x - WorldTypes.CELL_SIZE - animation.padding / WorldTypes.PIXELS_PER_UNIT)
		foliage_halo.x = maxi(foliage_halo.x, ceili(side / WorldTypes.CELL_SIZE))
		foliage_halo.y = maxi(foliage_halo.y, ceili(size.y / WorldTypes.CELL_SIZE) - 1)

func _compile_animation_frames() -> void:
	var original = texture.get_image()
	original.convert(Image.FORMAT_RGBA8)
	water_color = original.get_pixelv(Vector2i(_terrain_lookup[0][0].position))
	var result = EnvironmentAnimationAtlas.compile(original, _farm_lookup)
	animation_regions = result.lookup
	texture = ImageTexture.create_from_image(result.image)
	water_noise = WaterVisuals.noise_texture()

func animation_region(region: Rect2, position: Vector2i = Vector2i.ZERO) -> Dictionary:
	if not animation_regions.has(region):
		return {"region": region, "kind": EnvironmentAnimationAtlas.Kind.STILL, "padding": 0}
	var options: Array = animation_regions[region]
	return options[_variant(position, options.size())]

func _index_farm_rows() -> void:
	# Each row on the native sheet has left, middle, right and single sections.
	var side = terrain_transitions.side
	for stage in range(3):
		var sections: Array[Rect2] = []
		for section in range(4):
			sections.append(Rect2((10 + section) * side, 256 + stage * side, side, side))
		_farm_lookup.append(sections)

func _compile_floor_overlays(registry: ContentCatalog) -> void:
	var sources = {}
	for tile in range(registry.count()):
		var visual = registry.visual_for(tile)
		if registry.layer_for(tile) != WorldTypes.Layer.FLOOR or visual.kind != "atlas" or tile_connects(tile):
			continue
		sources[tile] = tile_region(tile, WorldTypes.Layer.FLOOR, 0, Vector2i.ZERO)
	texture = ImageTexture.create_from_image(floor_overlays.compile(texture.get_image(), sources, terrain_transitions))

func floor_quarter(tile: int, corners: int, quarter: int, junction: Vector2i) -> Rect2:
	var options: Array = floor_overlays.lookup[tile][corners][quarter]
	return options[_variant(junction, options.size())]

func _compile_content(registry: ContentCatalog) -> void:
	_sources.resize(registry.count())
	_visual_layers.resize(registry.count())
	_terrain_materials.resize(registry.count())
	_connected.resize(registry.count())
	_connection_groups.resize(registry.count())
	_connection_targets.resize(registry.count())
	_terrain_land.resize(registry.count())
	_bridge_tiles.resize(registry.count())
	_farm_stages.resize(registry.count())
	_grass_densities.resize(registry.count())
	_shadow_profiles.resize(registry.count())
	_spatial_bushes.resize(registry.count())
	_mesh_presets.resize(registry.count())
	var shadows = {}
	for id in registry.shadow_profiles():
		shadows[id] = ShadowCasterProfile.new(registry.shadow_profiles()[id])
	for tile in range(registry.count()):
		var visual = registry.visual_for(tile)
		var layer = registry.layer_for(tile)
		_grass_densities[tile] = visual.meadow_density
		# Keep old save/content IDs readable, but retire the bare dead-tree card
		# together with its caster. Small stumps/logs now supply deadwood detail.
		var retired_dead_tree = tile == WorldTypes.Tile.DEAD_TREE
		_shadow_profiles[tile] = shadows["none" if retired_dead_tree else visual.shadow]
		# A bridge carries a raised plank surface. The supports extend
		# towards the camera below the joint between neighbouring planks.
		if visual.kind == "bridge" and visual.shadow == "none":
			_shadow_profiles[tile] = ShadowCasterProfile.new({"anchor": [4, 7], "parts": [
				{"kind": "box", "center": [0, 2.75, 0], "size": [8, 0.5, 8]}]})
		_spatial_bushes[tile] = int(visual.spatial_bush)
		if _shadow_profiles[tile].casts_shadow() and not shadow_layers.has(layer):
			shadow_layers.append(layer)
		if visual.meadow_density > 0.0:
			grass_tiles.append(tile)
		_sources[tile] = visual.source
		_visual_layers[tile] = visual.atlas_layer
		_connection_groups[tile] = visual.group_mask
		_connection_targets[tile] = visual.target_mask
		_terrain_land[tile] = int(registry.has_flag(tile, ContentCatalog.Flag.LAND))
		if retired_dead_tree: continue
		match visual.kind:
			"roof":
				continue # Invisible overhead solids use the shared shadow batches.
			"mesh":
				assert(mesh_objects.presets.has(visual.mesh), "Unknown mesh object preset: " + visual.mesh)
				_mesh_presets[tile] = visual.mesh
				if not mesh_layers.has(layer):
					mesh_layers.append(layer)
				foliage_halo = foliage_halo.max(mesh_objects.presets[visual.mesh].halo)
				continue
			"farm_row":
				var stage: int = visual.row_stage
				_farm_stages[tile] = stage + 1
				_connected[tile] = 1
				if layer == WorldTypes.Layer.PLANT:
					plant_regions[tile] = _farm_lookup[stage][3]
				continue
			"bridge":
				_bridge_tiles[tile] = 1
				_connected[tile] = 1
				continue
			"terrain":
				var material: int = TerrainBlendAtlas.Surface[visual.material.to_upper()]
				_terrain_materials[tile] = material
				if visual.source < 0:
					_regions[tile] = _terrain_blend_lookup[TerrainBlendAtlas.key(material, material, material, material)][0]
					_connected[tile] = 1
					continue
			"sprite":
				var region: Array = visual.region
				plant_regions[tile] = Rect2(region[0], region[1], region[2], region[3])
				_regions[tile] = plant_regions[tile]
				continue
		_connected[tile] = int(layers[_visual_layers[tile]][_sources[tile]].connected)

func shadow_profile(tile: int) -> ShadowCasterProfile:
	return _shadow_profiles[tile] if has_tile(tile) else null

func grass_density(tile: int) -> float:
	return _grass_densities[tile] if has_tile(tile) else 0.0

func spatial_bush(tile: int) -> bool:
	return has_tile(tile) and _spatial_bushes[tile] != 0

func mesh_preset(tile: int, world: WorldData = null, cell: Vector2i = Vector2i.ZERO) -> String:
	if tile == WorldTypes.Tile.TREE and world != null:
		return tree_family(world.chunks, cell, world.climate_offset, world.climate_seed, world.climate_enabled)
	return _mesh_presets[tile] if has_tile(tile) else ""

# Both map scales use the same native young trees on the viewer's side
# of a building, work yard or lane. Only generated site data participates.
const SMALL_TREE = {
	"biome:tropical": "biome:tropical-subcanopy",
	"biome:acacia": "biome:acacia-young",
	"biome:spruce": "biome:spruce-young",
}

static func tree_family(chunks: Dictionary, cell: Vector2i, offset: Vector2i, seed_value: int, climate: bool) -> String:
	var key = "woodland:tree"
	if climate:
		key = WorldClimate.tree_preset(WorldClimate.tree_species_at(chunks, cell, cell + offset, seed_value))
	if _in_front(chunks, cell): return "yard:" + SMALL_TREE.get(key, key)
	if key.begins_with("biome:tropical") and _harvest_tree(chunks, cell): return "orchard:tree"
	return _stand(key, chunks, cell, cell + offset, seed_value) if climate else key

# A harvesting ladder sits one cell below the supporting tree. Keep
# the same ripe crown in the walk camera and in the chart snapshot.
static func _harvest_tree(chunks: Dictionary, cell: Vector2i) -> bool:
	var foot := cell + Vector2i.DOWN
	var owner := WorldData.chunk_at(foot)
	var chunk = chunks.get(owner)
	if chunk == null: return false
	var site: PackedByteArray = chunk.get("settlement", PackedByteArray()) if chunk is Dictionary else chunk.settlement
	if site.is_empty(): return false
	var local = foot - owner * WorldTypes.CHUNK_SIZE
	var index: int = local.y * WorldTypes.CHUNK_SIZE + local.x
	return site[index] == SettlementArt.Finish.NONE and SettlementArt.exterior(site[SettlementArt.CELLS + index]) == "ladder"

# A mature crown reaches three cells up and one either side of its trunk.
# Check a strip of each chunk once. Protect floor edges down the centre,
# and individual props even on unpaved ground and in the next column.
static func _in_front(chunks: Dictionary, cell: Vector2i) -> bool:
	const N = WorldTypes.CHUNK_SIZE
	var pos = cell + Vector2i.UP
	var remaining = 3
	while remaining > 0:
		var owner = WorldData.chunk_at(pos)
		var local = pos - owner * N
		var rows = mini(remaining, local.y + 1)
		for dx in range(-int(local.x == 0), 1 + int(local.x == N - 1)):
			var chunk = chunks.get(owner + Vector2i(dx, 0))
			if chunk == null: continue
			var site: PackedByteArray = chunk.get("settlement", PackedByteArray()) if chunk is Dictionary else chunk.settlement
			if site.is_empty(): continue
			var x = local.x - dx * N
			for row in rows:
				var start = (local.y - row) * N
				if dx == 0 and site[start + x]: return true
				var items = start + SettlementArt.CELLS
				for i in range(maxi(x - 1, 0), mini(x + 2, N)):
					if site[items + i] > SettlementArt.YARD: return true
		pos.y -= rows
		remaining -= rows
	return false

# The walk camera and the chart use this same root decision. Wind-pruned
# ridges carry low, open crowns. Damp tropical hollows favour palms, while
# closed stands keep the established mix and their widely spaced emergents.
# A tree responds to the parent landform, independently of a temporary
# puddle or the current visibility of its neighbouring chunks.
static func _stand(key: String, chunks: Dictionary, cell: Vector2i, geographic: Vector2i, seed_value: int) -> String:
	if key == "biome:mangrove": return key
	var owner := WorldData.chunk_at(cell)
	var data = chunks.get(owner)
	if not data: return key
	var heights: PackedFloat32Array
	if data is Dictionary:
		heights = data.get("landform_height", PackedFloat32Array())
		if heights.is_empty(): heights = data.get("elevation", PackedFloat32Array())
	else:
		heights = data.landform_height if not data.landform_height.is_empty() else data.elevation
	if heights.is_empty(): return key
	var local := cell - owner * WorldTypes.CHUNK_SIZE
	var height := heights[local.y * WorldTypes.CHUNK_SIZE + local.x]
	var district := RenderKernel.island_landscape(geographic, seed_value, height, 255, 255).x
	var chance := WorldTypes.coordinate_hash(WorldGeography.wrap_x(geographic.x), geographic.y, seed_value+7119) & 255
	if key in ["biome:tropical-subcanopy", "biome:palm"]:
		if district == TerrainHabitat.District.FEN and chance < 136: key = "biome:palm"
		if district == TerrainHabitat.District.DOWNS and chance < 150: key = "biome:tropical-subcanopy"
		return key + _rainforest_layer(geographic, seed_value)
	match district:
		TerrainHabitat.District.FEN:
			if key in ["biome:acacia-young","biome:juniper"] and chance < 148: return "biome:acacia"
		TerrainHabitat.District.RIDGE:
			if key in ["biome:acacia","biome:acacia-young"] and chance < 128: return "biome:juniper"
			if chance < 206: return "hill:" + SMALL_TREE.get(key,key)
		TerrainHabitat.District.DOWNS:
			if chance < 126 and key != "biome:juniper": return "hill:" + SMALL_TREE.get(key,key)
	return key

# Compete for the upper canopy in world space. A four-neighbour minimum
# earns a middle crown. Only the minimum in a 5×5 patch can rise above it.
# Ranks do not depend on which trees are loaded, felled or visible.
static func _rainforest_layer(p: Vector2i, seed_value: int) -> String:
	var salt := seed_value + 24113
	var rank := WorldTypes.coordinate_hash(WorldGeography.wrap_x(p.x), p.y, salt)
	for d: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if WorldTypes.coordinate_hash(WorldGeography.wrap_x(p.x + d.x), p.y + d.y, salt) < rank:
			return ":low"
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			if absi(dx) + absi(dy) <= 1: continue
			if WorldTypes.coordinate_hash(WorldGeography.wrap_x(p.x + dx), p.y + dy, salt) < rank:
				return ":mid"
	return ":tall"

func sprite_bottom_margin(region: Rect2) -> float:
	return region.size.y - _opaque_bottoms.get(region, region.size.y)

func _compile_sprite_bottoms() -> void:
	# Only alpha-card profiles need texture grounding. Compile all of their
	# regions, on any atlas layer, without generating geometry from texels.
	var regions = {}
	for tile in range(_shadow_profiles.size()):
		if _shadow_profiles[tile].sprite_height <= 0.0:
			continue
		if is_farm_row(tile):
			for region in _farm_lookup[_farm_stages[tile] - 1]:
				regions[animation_region(region).region] = true
		elif _regions.has(tile):
			regions[_regions[tile]] = true
		else:
			for options in layers[_visual_layers[tile]][_sources[tile]].lookup:
				for region in options:
					regions[region] = true
	var image = texture.get_image()
	for region: Rect2 in regions:
		var bottom = int(region.size.y)
		while bottom > 0:
			var opaque = false
			for x in range(int(region.size.x)):
				if image.get_pixel(int(region.position.x) + x, int(region.position.y) + bottom - 1).a >= 0.5:
					opaque = true
					break
			if opaque:
				break
			bottom -= 1
		_opaque_bottoms[region] = bottom
	_opaque_bottoms.make_read_only()

func _build_receiver_masks(image: Image) -> void:
	var side = terrain_transitions.side
	var regions: Array[Rect2] = []
	for options in _terrain_blend_lookup.values():
		regions.append_array(options)
	# R meadow, G mud (1 fill, 1/3 accents), B sand (1) or dry lip (16–48/255).
	# Bank tiles contain warm earth
	# and the ordinary water key, so no bank-specific water palette is needed.
	# A identifies exposed swash substrate:
	# 1/3 earth rim, 2/3 mud rim, 1 sand. Grass and raised faces stay dry.
	# Reserved A=1/255 identifies a raised bank face for snow. It remains below
	# every existing wet-receiver threshold and changes no dry pigment or wash.
	# Regions are canonical terrain only, so identical colours in an object sprite,
	# road, farm bed or floor cannot accidentally inherit surface treatments.
	var surface = Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	surface.fill(Color(0, 0, 0, 0))
	var grass = image.get_pixelv(TerrainBlendAtlas.GRASS_KEY)
	var material = TerrainBlendAtlas.Surface.MUD
	var mud_region: Rect2 = _terrain_blend_lookup[TerrainBlendAtlas.key(material, material, material, material)][0]
	var mud = image.get_pixel(int(mud_region.position.x), int(mud_region.position.y))
	var mud_accents: Dictionary[int, bool] = {}
	for index in range(2,terrain_transitions.palette.size()):
		mud_accents[terrain_transitions.palette[index].to_rgba32()] = true
	var sand_colors: Dictionary[int, float] = {}
	var sand = TerrainBlendAtlas.SAND_ART.get_image()
	for y in range(sand.get_height()):
		for x in range(sand.get_width()):
			var color = sand.get_pixel(x, y).to_rgba32()
			sand_colors[color] = 1.0
	for region in regions:
		if _grass_masks.has(region):
			continue
		var mask = PackedByteArray()
		mask.resize(side * side)
		for y in range(side):
			for x in range(side):
				var point = Vector2i(region.position) + Vector2i(x, y)
				var pixel = image.get_pixelv(point)
				var meadow = pixel == grass
				mask[y * side + x] = 255 if meadow else 0
				# The wave's reach determines which sand gets wet.
				var receiver = _shore_receivers[region][y * side + x] / 255.0
				var profile = _bank_faces[region][y * side + x]
				var soil = 1.0 if pixel == mud else (1.0/3.0 if mud_accents.has(pixel.to_rgba32()) else 0.0)
				# Green marks mud on dry land. Low banks use its bottom 16
				# codes for local wash depth, below the first mud pigment.
				var green = soil if receiver == 0.0 else profile / 255.0
				var orientation = 1.0 / 255.0 if receiver == 0.0 and profile == 1 else receiver
				var blue = profile / 255.0 if receiver == 0.0 and profile > 1 else sand_colors.get(pixel.to_rgba32(), 0.0)
				surface.set_pixelv(point, Color(float(meadow), green, blue, orientation))
		_grass_masks[region] = mask
	# Only constant four-corner fills can share one quad. A new painted
	# detail or a different wet receiver automatically preserves that tile.
	for kind in TerrainBlendAtlas.Surface.values():
		var key = TerrainBlendAtlas.key(kind,kind,kind,kind)
		if _constant_fill(_terrain_blend_lookup[key],image,surface):
			_uniform_terrain.append(key)
	terrain_surface_mask = ImageTexture.create_from_image(surface)

static func _constant_fill(regions: Array, image: Image, surface: Image) -> bool:
	var first: Vector2i = regions[0].position
	var ink = image.get_pixelv(first)
	var mask = surface.get_pixelv(first)
	for region: Rect2 in regions:
		for y in range(region.position.y,region.end.y):
			for x in range(region.position.x,region.end.x):
				if image.get_pixel(x,y) != ink or surface.get_pixel(x,y) != mask: return false
	return true

func grass_mask(region: Rect2) -> PackedByteArray:
	return _grass_masks[region]

func has_tile(tile: int) -> bool:
	return tile >= 0 and tile < _sources.size()

func tile_connects(tile: int) -> bool:
	return _connected[tile] != 0

func tiles_connect(tile: int, other: int) -> bool:
	if not has_tile(tile) or not has_tile(other):
		return false
	return tile == other or (_connection_targets[tile] & _connection_groups[other]) != 0

func is_bridge(tile: int) -> bool:
	return has_tile(tile) and _bridge_tiles[tile] != 0

func is_farm_row(tile: int) -> bool:
	return has_tile(tile) and _farm_stages[tile] != 0

func terrain_is_land(tile: int) -> bool:
	return has_tile(tile) and _terrain_land[tile] != 0

func terrain_material(tile: int) -> int:
	return _terrain_materials[tile] if has_tile(tile) else TerrainBlendAtlas.Surface.WATER

func terrain_key(a: int, b: int, c: int, d: int, gentle_mask: int = -1) -> int:
	# Authored previews without elevation use raised grass/mud and gentle sand.
	if gentle_mask < 0:
		return TerrainBlendAtlas.key(terrain_material(a), terrain_material(b), terrain_material(c), terrain_material(d))
	return TerrainBlendAtlas.key(TerrainBlendAtlas.profiled(terrain_material(a), bool(gentle_mask & 1)),
		TerrainBlendAtlas.profiled(terrain_material(b), bool(gentle_mask & 2)),
		TerrainBlendAtlas.profiled(terrain_material(c), bool(gentle_mask & 4)),
		TerrainBlendAtlas.profiled(terrain_material(d), bool(gentle_mask & 8)))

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
			var section = 1 if mask & 8 and mask & 32 else (0 if mask & 32 else 2)
			return Rect2(256 + section * 16, 320, 16, 32)
		if mask & (2 | 128):
			var section = 1 if mask & 2 and mask & 128 else (0 if mask & 128 else 2)
			return Rect2(304, 320 + section * 16, 16, 16)
		return Rect2(272, 320, 16, 32)
	return _regions[tile] if _regions.has(tile) else region(_visual_layers[tile], _sources[tile], mask, position)

func region(layer: int, source: int, mask: int, position: Vector2i) -> Rect2:
	var definition: Dictionary = layers[layer][source]
	var options: Array = definition.lookup[mask]
	var period: Vector2i = definition.periods.get(mask & 186, Vector2i.ZERO)
	if period.x > 0 and period.y > 0:
		# Authored multi-cell motifs, such as receding posts spaced every two
		# cells, retain their phase across chunks, negative maps and rebuilds.
		return options[(posmod(position.x, period.x) + posmod(position.y, period.y) * period.x) % options.size()]
	return options[_variant(position, options.size())]

func _variant(position: Vector2i, count: int) -> int:
	if count == 1:
		return 0
	# Mix both coordinates before weighted selection; Vector2i's general hash
	# modulo a small variant count produces visible repeating patterns.
	var value: int = (position.x ^ (position.y * 65537)) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return (value ^ (value >> 16)) % count
