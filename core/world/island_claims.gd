class_name IslandClaims
extends RefCounted

# Persistent identities and island IDs are independent of transient ENet peer
# numbers. The host assigns homes; terrain recipes never depend on ownership.
signal changed
const MAX_PLAYERS = 4096
var homes: Dictionary = {}

func home(player: String) -> Dictionary:
	return homes.get(player, {}).duplicate(true)

func assign(player: String, seed_value: int, density: float, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale, cluster_layout: int = TerrainGenerationProfile.DEFAULTS.ocean_cluster_layout) -> Error:
	if not valid_player(player):
		return ERR_INVALID_PARAMETER
	if homes.has(player):
		return OK
	if homes.size() >= MAX_PLAYERS:
		return ERR_OUT_OF_MEMORY
	var occupied = {}
	for record in homes.values():
		occupied[record.island] = true
	# Search the same expanding neighbourhood for every join. Occupancy affects
	# selection only; the geography of explored and unexplored regions is fixed.
	for ring in range(33):
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				if maxi(absi(x), absi(y)) != ring:
					continue
				var arch = OceanAtlas.archipelago(Vector2i(x, y), seed_value, density, island_scale, cluster_layout)
				for recipe in arch.get("islands", []):
					if not recipe.habitable or occupied.has(recipe.id):
						continue
					homes[player] = {"player": player, "island": recipe.id, "center": [recipe.center.x, recipe.center.y]}
					changed.emit()
					return OK
	return ERR_CANT_CREATE

func snapshot() -> Array:
	var result = []
	var players = homes.keys()
	players.sort()
	for player in players:
		result.append(homes[player].duplicate(true))
	return result

func restore(value: Variant, seed_value: int, density: float, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale, cluster_layout: int = TerrainGenerationProfile.DEFAULTS.ocean_cluster_layout) -> Error:
	if not value is Array or value.size() > MAX_PLAYERS:
		return ERR_FILE_CORRUPT
	var next = {}
	var occupied = {}
	for record in value:
		if not record is Dictionary or record.size() != 3 or not valid_player(record.get("player")) or not record.get("island") is String:
			return ERR_FILE_CORRUPT
		if next.has(record.player) or occupied.has(record.island) or not SaveService.pair(record.get("center"), -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true):
			return ERR_FILE_CORRUPT
		var recipe = OceanAtlas.recipe_for(record.island, seed_value, density, island_scale, cluster_layout)
		if recipe.is_empty() or not recipe.habitable or recipe.center != Vector2i(record.center[0], record.center[1]):
			return ERR_FILE_CORRUPT
		next[record.player] = {"player": record.player, "island": record.island, "center": [int(record.center[0]), int(record.center[1])]}
		occupied[record.island] = true
	homes = next
	changed.emit()
	return OK

static func valid_player(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number(false)
