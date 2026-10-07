class_name ModData
extends RefCounted

# Values crossing saves, commands and mod state are JSON, never engine objects.
const API_VERSION = 1
const CONTENT_VERSION = 1
const MAX_VALUE_BYTES = 64 * 1024

static func json_value(value: Variant, depth: int = 0) -> bool:
	if depth > 16:
		return false
	if value == null or value is bool or value is String:
		return true
	if value is int:
		return value >= -9007199254740991 and value <= 9007199254740991
	if value is float:
		return is_finite(value)
	if value is Array:
		if value.size() > 4096:
			return false
		for item in value:
			if not json_value(item, depth + 1):
				return false
		return true
	if value is Dictionary:
		if value.size() > 4096:
			return false
		for key in value:
			if not key is String or not json_value(value[key], depth + 1):
				return false
		return true
	return false

static func bounded_value(value: Variant) -> bool:
	return json_value(value) and JSON.stringify(value).to_utf8_buffer().size() <= MAX_VALUE_BYTES

static func digest(value: Variant) -> String:
	return JSON.stringify(_canonical(value), "", true).sha256_text()

static func _canonical(value: Variant) -> Variant:
	# Godot parses JSON numbers as floats. Equivalent integer-valued numbers must
	# have the same digest before and after a save round trip.
	if value is float and is_finite(value) and value == floor(value) and absf(value) <= 9007199254740991:
		return int(value)
	if value is Array:
		var result = []
		for item in value:
			result.append(_canonical(item))
		return result
	if value is Dictionary:
		var result = {}
		for key in value:
			result[key] = _canonical(value[key])
		return result
	return value

static func identifier(value: Variant) -> bool:
	if not value is String or value.is_empty() or value.length() > 64:
		return false
	for character in value:
		if not character in "abcdefghijklmnopqrstuvwxyz0123456789_":
			return false
	return value[0] in "abcdefghijklmnopqrstuvwxyz"

static func content_id(value: Variant) -> bool:
	if not value is String:
		return false
	var parts = value.split(":")
	return parts.size() == 2 and identifier(parts[0]) and identifier(parts[1])

static func relative_path(value: Variant) -> bool:
	if not value is String or value.is_empty() or value.is_absolute_path() or ":" in value or "\\" in value:
		return false
	for part in value.split("/"):
		if part in ["", ".", ".."] or part.begins_with("."):
			return false
	return true

static func copy_value(value: Variant) -> Variant:
	return value.duplicate(true) if value is Array or value is Dictionary else value
