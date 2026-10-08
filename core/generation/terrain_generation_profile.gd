class_name TerrainGenerationProfile
extends RefCounted

# Independent stage seeds and explicit settings make new maps reproducible.
# Settings and stable material IDs are independent of artwork atlas groups.
const VERSION = 19
const ADDITIVE_SETTINGS = ["mud_density", "island_density", "farm_density", "beach_density", "ocean_density", "ocean_island_scale", "ocean_coast_complexity", "ocean_cluster_layout", "vegetation_ecology"]
const DEFAULTS = {
	"coast_roughness": 0.55, "river_probability": 0.0, "pond_density": 1.0,
	"mud_density": 1.0, "island_density": 1.0, "farm_density": 1.0,
	"beach_density": 1.0, "ocean_density": 1.0, "ocean_island_scale": 0.35,
	"ocean_coast_complexity": 1.0,
	"ocean_cluster_layout": 1,
	"vegetation_ecology": 1,
	"tree_density": 0.28, "bush_density": 0.035, "dead_tree_ratio": 0.07,
	"forest_scale": 56, "ruin_density": 1.0, "ruin_spacing": 44,
	"starting_clearance": 12, "max_ruins": 256,
}
var coast_roughness: float = DEFAULTS.coast_roughness
var river_probability: float = DEFAULTS.river_probability
var pond_density: float = DEFAULTS.pond_density
var mud_density: float = DEFAULTS.mud_density
var beach_density: float = DEFAULTS.beach_density
var island_density: float = DEFAULTS.island_density
var ocean_density: float = DEFAULTS.ocean_density
var ocean_island_scale: float = DEFAULTS.ocean_island_scale
var ocean_coast_complexity: float = DEFAULTS.ocean_coast_complexity
var ocean_cluster_layout: int = DEFAULTS.ocean_cluster_layout
var vegetation_ecology: int = DEFAULTS.vegetation_ecology
var farm_density: float = DEFAULTS.farm_density
var tree_density: float = DEFAULTS.tree_density
var bush_density: float = DEFAULTS.bush_density
var dead_tree_ratio: float = DEFAULTS.dead_tree_ratio
var forest_scale: int = DEFAULTS.forest_scale
var ruin_density: float = DEFAULTS.ruin_density
var ruin_spacing: int = DEFAULTS.ruin_spacing
var starting_clearance: int = DEFAULTS.starting_clearance
var max_ruins: int = DEFAULTS.max_ruins

func snapshot() -> Dictionary:
	var result = {}
	for key in DEFAULTS:
		result[key] = get(key)
	return result

func copy() -> TerrainGenerationProfile:
	return from_dictionary(snapshot())

func clearing_radius(size: int) -> int:
	return mini(starting_clearance, maxi(2, size / 6))

func ocean_margin(size: int) -> int:
	# A visible water ring is part of generation, rather than a render crop.
	return maxi(2, ceili(size * 0.05))

static func from_dictionary(value: Variant) -> TerrainGenerationProfile:
	if not value is Dictionary:
		return null
	if value.size() < DEFAULTS.size() - ADDITIVE_SETTINGS.size() or value.size() > DEFAULTS.size():
		return null
	for key in value:
		if not DEFAULTS.has(key):
			return null
	var profile = TerrainGenerationProfile.new()
	for key in DEFAULTS:
		# Missing additive settings describe historical worlds, never new defaults.
		var historical_default = 1.0 if key == "ocean_island_scale" else 0.0
		var number: Variant = value.get(key, historical_default) if key in ADDITIVE_SETTINGS else value.get(key)
		if not (number is int or number is float) or not is_finite(float(number)) or absf(float(number)) > 1000000.0:
			return null
		if DEFAULTS[key] is int and float(number) != floor(float(number)):
			return null
		profile.set(key, number)
	if profile.coast_roughness < 0.0 or profile.coast_roughness > 0.8 or profile.river_probability < 0.0 or profile.river_probability > 1.0:
		return null
	if profile.pond_density < 0.0 or profile.pond_density > 4.0 or profile.tree_density < 0.0 or profile.tree_density > 0.6 or profile.bush_density < 0.0 or profile.bush_density > 0.15:
		return null
	if profile.mud_density < 0.0 or profile.mud_density > 3.0:
		return null
	if profile.beach_density < 0.0 or profile.beach_density > 3.0:
		return null
	if profile.island_density < 0.0 or profile.island_density > 3.0:
		return null
	if profile.ocean_density < 0.0 or profile.ocean_density > 2.0:
		return null
	if profile.ocean_island_scale < 0.25 or profile.ocean_island_scale > 1.0:
		return null
	if profile.ocean_coast_complexity < 0.0 or profile.ocean_coast_complexity > 1.0:
		return null
	if profile.ocean_cluster_layout not in [0, 1]:
		return null
	if profile.vegetation_ecology not in [0, 1]:
		return null
	if profile.farm_density < 0.0 or profile.farm_density > 3.0:
		return null
	if profile.dead_tree_ratio < 0.0 or profile.dead_tree_ratio > 0.7 or profile.ruin_density < 0.0 or profile.ruin_density > 4.0:
		return null
	if profile.forest_scale < 24 or profile.forest_scale > 256 or profile.ruin_spacing < 24 or profile.ruin_spacing > 256:
		return null
	if profile.starting_clearance < 4 or profile.starting_clearance > 32 or profile.max_ruins < 0 or profile.max_ruins > 256:
		return null
	return profile

static func valid_metadata(value: Variant, size: int) -> bool:
	if not value is Dictionary:
		return false
	if value.is_empty(): # Saves made before generation metadata remain supported.
		return true
	var version: Variant = value.get("version")
	if value.size() not in [3, 4] or not SaveService.integer(version, 2, VERSION) or from_dictionary(value.get("profile")) == null:
		return false
	for key in value:
		if key not in ["version", "profile", "start", "geography", "streaming"]:
			return false
	if version >= 7 and not value.profile.has("mud_density"):
		return false
	if version >= 9 and not value.profile.has("island_density"):
		return false
	if version >= 10 and not value.profile.has("farm_density"):
		return false
	if version >= 12 and not value.profile.has("beach_density"):
		return false
	if version >= 13 and not value.profile.has("ocean_density"):
		return false
	if version >= 16 and not value.profile.has("ocean_island_scale"):
		return false
	if version >= 17 and not value.profile.has("ocean_coast_complexity"):
		return false
	if version >= 18 and not value.profile.has("ocean_cluster_layout"):
		return false
	if version >= 19 and not value.profile.has("vegetation_ecology"):
		return false
	if value.has("geography") and (version < 13 or not OceanGeography.valid(value.geography, size)):
		return false
	if value.has("streaming") and (version < 14 or not ProceduralTerrain.valid_descriptor(value.streaming, size, int(version)) or value.has("geography") or value.profile.ocean_density <= 0.0):
		return false
	if version >= 13 and size >= OceanLayoutPass.MIN_SIZE and value.profile.ocean_density > 0.0 and not value.has("geography") and not value.has("streaming"):
		return false
	var start: Variant = value.get("start")
	if size == 0:
		return int(version) in [15, 16, 17, 18, 19] and value.has("streaming") and SaveService.pair(start, -WorldTypes.OCEAN_COORD_LIMIT, WorldTypes.OCEAN_COORD_LIMIT, true)
	if not start is Array or start.size() != 2:
		return false
	for coordinate in start:
		if not (coordinate is int or coordinate is float) or not is_finite(float(coordinate)) or float(coordinate) != floor(float(coordinate)) or coordinate < 0 or coordinate >= size:
			return false
	return true
