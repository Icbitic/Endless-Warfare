class_name DataChecks
extends RefCounted

static func native_value(value: Variant) -> Variant:
	# Godot's JSON parser represents all wire numbers as doubles. Restore exact
	# integers before the native boundary; arbitrary fractional values stay floats.
	if value is float and is_finite(value) and value == floor(value) and absf(value) <= 9007199254740991.0:
		return int(value)
	if value is Array:
		var result = []
		for entry in value:
			result.append(native_value(entry))
		return result
	if value is Dictionary:
		var result = {}
		for key in value:
			result[key] = native_value(value[key])
		return result
	return value

static func integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value)) and value >= minimum and value <= maximum

static func pair(value: Variant, minimum: float, maximum: float, integral: bool = false) -> bool:
	if not value is Array or value.size() != 2:
		return false
	for number in value:
		if not (number is int or number is float) or not is_finite(float(number)) or number < minimum or number > maximum or (integral and number != floor(number)):
			return false
	return true

static func digest(value: Variant) -> String:
	return JSON.stringify(_canonical(value)).sha256_text()

static func _canonical(value: Variant) -> Variant:
	if value is Dictionary:
		var result = {}
		var keys = value.keys()
		keys.sort()
		for key in keys:
			result[key] = _canonical(value[key])
		return result
	if value is Array:
		var result = []
		for entry in value:
			result.append(_canonical(entry))
		return result
	return value
