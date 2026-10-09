class_name ContentCatalog
extends RefCounted

# Built-in immutable definitions shared by generation and presentation.
var _definitions: Array[Dictionary] = []
var _ids: Dictionary = {}
var _fingerprint: String

func _init() -> void:
	for tile in range(TileCatalog.DEFINITIONS.size()):
		var entry: Array = TileCatalog.DEFINITIONS[tile]
		var id = "core:" + String(entry[0]).to_lower()
		var ground = entry[1] == WorldTypes.Layer.TERRAIN and tile != WorldTypes.Tile.WATER
		_ids[id] = tile
		_definitions.append({"id": id, "name": entry[0], "layer": entry[1],
			"walkable": ground or tile == WorldTypes.Tile.BRIDGE, "supports_objects": ground,
			"blocks_movement": entry[1] in [WorldTypes.Layer.FENCE, WorldTypes.Layer.WALL],
			"supports_bridges": tile == WorldTypes.Tile.WATER, "spans_water": tile == WorldTypes.Tile.BRIDGE})
	_fingerprint = DataChecks.digest(_definitions)

static func built_in() -> ContentCatalog:
	return ContentCatalog.new()

func resolve(id: String) -> int:
	return _ids.get(id, -1)

func is_valid(tile: int) -> bool:
	return tile >= 0 and tile < _definitions.size()

func layer_for(tile: int) -> int:
	return int(_definitions[tile].layer) if is_valid(tile) else -1

func id_for(tile: int) -> String:
	return _definitions[tile].id if is_valid(tile) else ""

func name_for(tile: int) -> String:
	return _definitions[tile].name if is_valid(tile) else "UNKNOWN"

func flag(tile: int, key: String) -> bool:
	return bool(_definitions[tile].get(key, false)) if is_valid(tile) else false

func count() -> int:
	return _definitions.size()

func fingerprint() -> String:
	return _fingerprint
