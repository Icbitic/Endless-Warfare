class_name ProceduralTerrain
extends RefCounted

const OCEAN_TERRAIN = preload("res://core/generation/ocean_terrain.gd")
# Coordinate-addressed storage regions and geographic features are separate.
# Complete islands use stable recipes; adjacent regions copy the same baseline.
const VERSION = 2
const REGION_SIZE = 512
const MIN_WORLD_SIZE = 1024
const MAX_EDITS = 262144

static func region_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x, REGION_SIZE), WorldTypes.floor_div(cell.y, REGION_SIZE))

static func region_rect(coords: Vector2i, size: int) -> Rect2i:
	var bounds = Rect2i(coords * REGION_SIZE, Vector2i.ONE * REGION_SIZE)
	return bounds if size == 0 else bounds.intersection(Rect2i(0, 0, size, size))

static func descriptor(registry: ContentRegistry = null, ocean: bool = false) -> Dictionary:
	return {"version": VERSION if ocean else 1, "region_size": REGION_SIZE, "rules_hash": rules_hash(registry if registry else ContentRegistry.built_in())}

static func rules_hash(registry: ContentRegistry) -> String:
	# Content artwork/name updates remain compatible. Generation-affecting core
	# rule changes need an explicit migration rather than a different baseline.
	var rules = []
	for tile in range(TileCatalog.DEFINITIONS.size()):
		var record = [registry.id_for(tile), registry.layer_for(tile)]
		for flag in ["walkable", "supports_objects", "blocks_movement", "supports_bridges", "spans_water"]:
			record.append(registry.flag(tile, flag))
		rules.append(record)
	return JSON.stringify(rules).sha256_text()

static func valid_descriptor(value: Variant, size: int, generator_version: int) -> bool:
	var compatible = (size == 0 and generator_version in [15, 16, 17, 18, 19] and value is Dictionary and value.get("version") == VERSION) or (size >= MIN_WORLD_SIZE and generator_version in [14, 15, 16, 17, 18, 19] and value is Dictionary and value.get("version") == 1)
	return compatible and value.size() == 3 and value.get("region_size") == REGION_SIZE and value.get("rules_hash") is String and value.rules_hash.length() == 64 and value.rules_hash.is_valid_hex_number(false)

static func generate_region(coords: Vector2i, size: int, seed_value: int, profile: TerrainGenerationProfile, content: ContentRegistry) -> Dictionary:
	if size == 0:
		return OCEAN_TERRAIN.generate_region(coords, seed_value, profile, content)
	var bounds = region_rect(coords, size)
	if not bounds.has_area():
		return {"error": ERR_INVALID_PARAMETER}
	var plan = OceanLayoutPlan.create(size, seed_value, profile)
	var result = {"error": OK, "chunks": {}, "geography": {"island_groups": []}, "start": plan.start}
	for recipe in plan.island_groups:
		if not recipe.bounds.intersects(bounds):
			continue
		var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
		var generator = TerrainGenerator.new()
		var error = generator.generate_island_group(source, recipe, profile)
		if error != OK:
			return {"error": error}
		var offset: Vector2i = recipe.bounds.position
		for chunk_coords in source.chunks:
			var chunk: WorldChunkData = source.chunks[chunk_coords]
			for cell in range(chunk.terrain.size()):
				var tile = chunk.terrain[cell]
				var position = offset + chunk_coords * WorldTypes.CHUNK_SIZE + Vector2i(cell % WorldTypes.CHUNK_SIZE, cell / WorldTypes.CHUNK_SIZE)
				if tile != WorldTypes.Tile.WATER and bounds.has_point(position):
					_write(result.chunks, position, 0, tile)
			for local in chunk.objects:
				var position = offset + chunk_coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
				if bounds.has_point(position):
					_write(result.chunks, position, local.z, chunk.objects[local])
		result.geography.island_groups.append(recipe.duplicate(true))
	return result

static func _write(chunks: Dictionary, position: Vector2i, layer: int, tile: int) -> void:
	var coords = WorldData.chunk_at(position)
	if not chunks.has(coords):
		chunks[coords] = WorldChunkData.new()
	chunks[coords].set_cell(position - coords * WorldTypes.CHUNK_SIZE, layer, tile)
