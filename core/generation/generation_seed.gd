class_name GenerationSeed
extends RefCounted

# Namespaces keep independent generation stages stable when others are added.
static func random_for(seed_value: int, address: Vector2i, salt: String) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = ("%d:%d:%d:%s" % [seed_value, address.x, address.y, salt]).sha256_text().substr(0, 15).hex_to_int()
	return rng
