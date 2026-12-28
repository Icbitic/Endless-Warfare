extends RefCounted

# Different supplies tell the story of the same expedition at nearby stops.
# Only unpaved outdoor fixtures participate. Keep the simulation and save
# unchanged, and resolve the same drawings for a detailed or distant camera.
const R = WorldClimate.Region
enum Trip { CHART, PLANTS, WEATHER, ICE, CROSSING }
const ROUTES = {
	R.EQUATORIAL: [Trip.PLANTS, Trip.PLANTS, Trip.WEATHER, Trip.CHART],
	R.SUBTROPICAL: [Trip.PLANTS, Trip.WEATHER, Trip.CHART],
	R.TEMPERATE: [Trip.PLANTS, Trip.WEATHER, Trip.CHART],
	R.COLD: [Trip.PLANTS, Trip.WEATHER, Trip.CHART, Trip.CROSSING],
	R.POLAR: [Trip.ICE, Trip.WEATHER, Trip.CROSSING, Trip.ICE, Trip.CHART],
}

static func _trip(address: Vector2i, seed_value: int) -> int:
	var choices: Array = ROUTES[WorldClimate.woodland_region(address, seed_value)]
	var sector = WorldGeography.canonical(address + Vector2i(128,128))
	var key := WorldTypes.coordinate_hash(WorldTypes.floor_div(sector.x,256), WorldTypes.floor_div(sector.y,256), seed_value + 311)
	return choices[key % choices.size()]

static func drawings(places: Dictionary[Vector2i, String], offset: Vector2i, seed_value: int) -> Dictionary[Vector2i, String]:
	var result: Dictionary[Vector2i, String] = {}
	for root in places:
		var anchor := places[root]
		if anchor not in ["survey-tripod", "trail-tent", "fallen-signal", "waystone"]: continue
		var trip := _trip(root + offset, seed_value)
		if trip == Trip.CHART: continue
		if anchor == "waystone":
			if trip in [Trip.ICE, Trip.CROSSING]: result[root] = "flag-cairn"
			continue
		if anchor == "fallen-signal" and trip in [Trip.ICE, Trip.WEATHER]:
			result[root] = "windsock"
		# Stops are 23+ cells apart. Accessories stand at most four cells
		# away on each axis, so only the neighbouring stop can dress one.
		for p in places:
			var distance := root.distance_squared_to(p)
			if distance > 32: continue
			var item := places[p]
			match anchor:
				"survey-tripod":
					if trip == Trip.PLANTS and item in ["chart-board", "trail-map"]:
						result[p] = "herbarium"
					if item in ["crate", "parcel"]:
						if trip == Trip.ICE: result[p] = "ice-samples"
						elif trip == Trip.PLANTS: result[p] = "field-pack"
				"fallen-signal":
					if trip in [Trip.ICE, Trip.CROSSING] and item == "beams":
						result[p] = "expedition-sled"
				"trail-tent":
					if item not in ["basket", "woodpile", "sack"]: continue
					if trip in [Trip.ICE, Trip.CROSSING]:
						if distance >= 9: result[p] = "expedition-sled"
					else:
						result[p] = "field-pack"
	return result
