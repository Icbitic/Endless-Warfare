class_name ProceduralTerrain
extends RefCounted

# Coordinate-addressed storage regions and geographic features are separate.
# Complete islands use stable recipes; adjacent regions copy the same baseline.
const VERSION = 3
const REGION_SIZE = 512
const MAX_EDITS = 262144

static func region_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x, REGION_SIZE), WorldTypes.floor_div(cell.y, REGION_SIZE))

static func region_rect(coords: Vector2i) -> Rect2i:
	return Rect2i(coords * REGION_SIZE, Vector2i.ONE * REGION_SIZE)

static func descriptor(registry: ContentCatalog = null) -> Dictionary:
	return {"version": VERSION, "region_size": REGION_SIZE, "rules_hash": rules_hash(registry if registry else ContentCatalog.built_in())}

static func rules_hash(registry: ContentCatalog) -> String:
	# A procedural baseline is valid only with the same generation rules.
	# Artwork and display-name updates do not alter the baseline.
	var rules = []
	for tile in range(TileCatalog.DEFINITIONS.size()):
		var record = [registry.id_for(tile), registry.layer_for(tile)]
		for flag in ["walkable", "supports_objects", "blocks_movement", "supports_bridges", "spans_water"]:
			record.append(registry.flag(tile, flag))
		rules.append(record)
	return JSON.stringify(rules).sha256_text()

static func valid_descriptor(value: Variant, size: int, generator_version: int) -> bool:
	if size != 0 or generator_version != TerrainGenerationProfile.VERSION:
		return false
	if not value is Dictionary or value.size() != 3 or value.get("version") != VERSION or value.get("region_size") != REGION_SIZE:
		return false
	var hash_value: Variant = value.get("rules_hash")
	return hash_value is String and hash_value.length() == 64 and hash_value.is_valid_hex_number(false)

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	return OceanTerrain.generate_region(coords, seed_value, profile, content)
