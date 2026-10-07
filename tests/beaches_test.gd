extends SceneTree

const GROUND = [WorldTypes.Tile.WATER, WorldTypes.Tile.LAND, WorldTypes.Tile.MUD, WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]
var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("BEACHES: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	for seed_value in [1, 42, 12345, 99]:
		_check_generation(seed_value)
	_check_compatibility()
	_check_materials()
	print("BEACHES_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _check_generation(seed_value: int) -> void:
	var generator = TerrainGenerator.new()
	var world = WorldData.new(256, seed_value)
	check(generator.generate(world) == OK, "beach map generates")
	var reported: Dictionary = generator.report.beaches.duplicate()
	var profile = TerrainGenerationProfile.new()
	profile.beach_density = 0.0
	var original = WorldData.new(256, seed_value)
	check(generator.generate(original, profile) == OK and generator.report.beaches.sand_cells == 0 and generator.report.beaches.wet_sand_cells == 0, "beaches can be disabled")
	var context = TerrainGenerationContext.new(world, profile)
	for y in range(world.map_size):
		for x in range(world.map_size):
			context.land[y * context.size + x] = int(world.get_cell(x, y, 0) != WorldTypes.Tile.WATER)
	var ocean = BeachesPass.ocean_mask(context)
	var dry = 0
	var wet = 0
	var pools = 0
	var same_geography = true
	var coast_only = true
	var clear_wet = true
	var sparse_dry = 0
	var supports = true
	var pool_banks = true
	for y in range(context.size):
		for x in range(context.size):
			var tile = world.get_cell(x, y, 0)
			same_geography = same_geography and (tile == WorldTypes.Tile.WATER) == (original.get_cell(x, y, 0) == WorldTypes.Tile.WATER)
			if tile == WorldTypes.Tile.WATER:
				if ocean[y * context.size + x] == 0:
					pools += 1
					for dy in range(-2, 3):
						for dx in range(-2, 3):
							var neighbor = world.get_cell(x + dx, y + dy, 0)
							pool_banks = pool_banks and neighbor not in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]
				continue
			if tile not in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]:
				continue
			dry += int(tile == WorldTypes.Tile.SAND)
			wet += int(tile == WorldTypes.Tile.WET_SAND)
			clear_wet = clear_wet and (tile != WorldTypes.Tile.WET_SAND or not world.has_cell(x, y, WorldTypes.Layer.PLANT))
			sparse_dry += int(tile == WorldTypes.Tile.SAND and world.has_cell(x, y, WorldTypes.Layer.PLANT))
			supports = supports and world.content.flag(tile, "walkable") and world.content.flag(tile, "supports_objects")
			var nearby = false
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					if abs(dx) + abs(dy) > 6 or x + dx < 0 or y + dy < 0 or x + dx >= context.size or y + dy >= context.size:
						continue
					nearby = nearby or ocean[(y + dy) * context.size + x + dx] != 0
			coast_only = coast_only and nearby
	check(dry == reported.sand_cells and wet == reported.wet_sand_cells and dry > 100 and wet > 100, "seed %d contains reported wet and dry beach stretches" % seed_value)
	check(dry + wet < context.size * context.size * 0.08, "beaches remain a sparse part of the world")
	check(same_geography and coast_only, "beaches preserve islands and remain within six cells of ocean water")
	check(pools > 0 and pool_banks, "enclosed pools retain their original muddy/grass banks")
	check(clear_wet and sparse_dry < dry * 0.02 and supports, "wet sand stays clear; dry sand has sparse vegetation and supports construction")
	var decoded = SaveService.decode(JSON.parse_string(JSON.stringify(SaveService.encode(world))))
	check(decoded.error == OK and decoded.world.snapshot() == world.snapshot(), "sand terrain and profile survive JSON persistence")

func _check_compatibility() -> void:
	var profile = TerrainGenerationProfile.new()
	profile.beach_density = 0.0
	var old = WorldData.new(128, 42)
	TerrainGenerator.new().generate(old, profile)
	var document = SaveService.encode(old)
	document.content_ids.resize(19) # Before the two appended beach handles.
	document.world.generation.version = 11
	document.world.generation.profile.erase("beach_density")
	var result = SaveService.decode(JSON.parse_string(JSON.stringify(document)))
	check(result.error == OK, "pre-beach tables and version-11 metadata remain readable")
	if result.error == OK:
		check(result.world.snapshot().chunks == old.snapshot().chunks and result.world.generation_info.version == 11 and result.world.generation_info.profile.beach_density == 0.0, "historical worlds retain every cell and never acquire beaches on load")
	var current = SaveService.encode(old)
	for value in [-1.0, 3.1, NAN, "sand"]:
		var invalid = current.duplicate(true)
		invalid.world.generation.profile.beach_density = value
		check(SaveService.decode(invalid).error != OK, "invalid beach density is rejected")
	current.world.generation.profile.erase("beach_density")
	check(SaveService.decode(current).error != OK, "version-12 metadata requires beach density")
	var registry = ContentRegistry.new()
	check(registry.patch_tile("fixture", "core:sand", {"walkable": false}) == OK and registry.freeze([], {}) == OK, "mods can change sand gameplay flags")
	var disabled = WorldData.new(128, 42, registry)
	var generator = TerrainGenerator.new()
	check(generator.generate(disabled) == OK and generator.report.beaches.sand_cells == 0 and generator.report.beaches.wet_sand_cells == 0, "generation respects mod-disabled beach ground")

func _check_materials() -> void:
	var registry = ContentRegistry.new()
	check(registry.register_tile("coast", {"id": "coast:dunes", "layer": 0, "visual": {"base": "core:sand"}, "walkable": true, "supports_objects": true}) == OK, "content mods can inherit dry sand")
	check(registry.register_tile("coast", {"id": "coast:tidal", "layer": 0, "visual": {"base": "core:wet_sand"}, "walkable": true, "supports_objects": true}) == OK and registry.freeze([], {}) == OK, "content mods can inherit wet sand")
	var visuals = TileVisuals.new(registry)
	check(visuals.valid and visuals._terrain_blend_lookup.size() == 625, "all five-material corners compile")
	check(visuals.uses_terrain_corners(registry.resolve("coast:dunes")) and visuals.terrain_material(registry.resolve("coast:tidal")) == visuals.terrain_material(WorldTypes.Tile.WET_SAND), "mod terrain inherits native corner blending")
	var atlas = visuals.texture.get_image()
	var original: Image = load("res://asset/Tiles.png").get_image()
	original.convert(Image.FORMAT_RGBA8)
	check(atlas.get_region(Rect2i(Vector2i.ZERO, original.get_size())).get_data() == original.get_data(), "the original atlas remains byte-identical in runtime copies")
	var water = original.get_pixel(64, 24)
	var patterns: Image = load("res://asset/terrain/beach-sand.png").get_image()
	var palette = {}
	for x in range(patterns.get_width()):
		for y in range(8):
			palette[patterns.get_pixel(x, y).to_rgba32()] = true
	for a in range(5):
		for b in range(5):
			for c in range(5):
				for d in range(5):
					var materials = [a, b, c, d]
					var land = 0
					var soil = 0
					for bit in range(4):
						land |= int(materials[bit] != 0) << bit
						soil |= int(materials[bit] == 2) << bit
					var key = TerrainBlendAtlas.key(a, b, c, d)
					var region = visuals.material_region(key, Vector2i(17, 31))
					var image = atlas.get_region(Rect2i(region))
					check(region.size == Vector2(8, 8) and Rect2(Vector2.ZERO, atlas.get_size()).encloses(region), "material corner has a valid native-pixel region")
					if materials.all(func(material): return material < 3):
						check(region == visuals.terrain_region(land, Vector2i(17, 31), soil), "all 81 legacy corner combinations retain their variants")
					else:
						var shore = atlas.get_region(Rect2i(visuals.terrain_region(land, Vector2i.ZERO)))
						for y in range(8):
							for x in range(8):
								check((image.get_pixel(x, y) == water) == (shore.get_pixel(x, y) == water), "sand preserves every authored water silhouette")
					if materials.all(func(material): return material >= 3):
						check(visuals.grass_mask(region).count(255) == 0, "beaches spawn no procedural grass")
						for y in range(8):
							for x in range(8):
								check(palette.has(image.get_pixel(x, y).to_rgba32()), "beaches contain only the separate sand palette")
	var world = WorldData.new(32, 1, registry)
	for tile in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND, registry.resolve("coast:dunes"), registry.resolve("coast:tidal")]:
		check(WorldCommands.place_tile(world, Vector2i(8, 8), tile) == OK and world.is_walkable(Vector2i(8, 8)), "core and mod sand participate in navigation")
		check(WorldCommands.place_tile(world, Vector2i(8, 8), WorldTypes.Tile.CLEAN_FLOOR) == OK, "sand supports floors")
	print("BEACHES_ATLAS: ", visuals.texture_size, "; combinations=", visuals._terrain_blend_lookup.size())
