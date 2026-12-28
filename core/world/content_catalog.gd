class_name ContentCatalog
extends RefCounted

# No per-world copies, inferred behavior, resource loading or JSON parsing.
# The content compiler validates these immutable tables for both runtimes.
const Flag = BuiltinContent.Flag

static func built_in() -> ContentCatalog:
	return ContentCatalog.new()

func resolve(id: String) -> int:
	return BuiltinContent.IDS.get(id, -1)

func is_valid(tile: int) -> bool:
	return tile >= 0 and tile < BuiltinContent.RECORDS.size()

func layer_for(tile: int) -> int:
	return BuiltinContent.LAYERS[tile] if is_valid(tile) else -1

func source_for(tile: int) -> int:
	return BuiltinContent.RECORDS[tile].visual.source if is_valid(tile) else -1

func visual_layer_for(tile: int) -> int:
	return BuiltinContent.RECORDS[tile].visual.atlas_layer if is_valid(tile) else -1

func visual_for(tile: int) -> Dictionary:
	return BuiltinContent.RECORDS[tile].visual if is_valid(tile) else {}

func shadow_profiles() -> Dictionary:
	return BuiltinContent.SHADOW_PROFILES

func id_for(tile: int) -> String:
	return BuiltinContent.RECORDS[tile].id if is_valid(tile) else ""

func name_for(tile: int) -> String:
	return BuiltinContent.RECORDS[tile].key if is_valid(tile) else "UNKNOWN"

func has_flag(tile: int, flag: int) -> bool:
	return is_valid(tile) and (BuiltinContent.FLAGS[tile] & flag) != 0

func count() -> int:
	return BuiltinContent.RECORDS.size()

func fingerprint() -> String:
	return BuiltinContent.FINGERPRINT

func rules_hash() -> String:
	return BuiltinContent.RULES_HASH
