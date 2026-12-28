class_name IslandDetails
extends RefCounted

# Cosmetic habitats share immutable world addresses. Groups remain identical
# across chunk seams without changing simulation cells.
const BLOCK = 6
const HALO = 16
const SITE_SALT = 91487
const NEST_PERIOD = 1409
# Single bright marks are easy to misread as part of the tree behind
# them. Reserve a sight line down the column to the foot of the plant.
const ACCENTS = ["mushrooms", "berry-bush", "wildflowers", "flowering-shrub",
	"ginger", "hibiscus", "pineapple", "strawflower", "heath", "bilberry", "cottongrass", "saxifrage"]
const KINDS = ["flowering-shrub","fern","leaf-pile","acorns","clover","broadleaf-weed",
	"mossy-rock","lichen-rock","shells","seaweed","driftwood","barnacle-rock",
	"lily-pad","pottery","masonry","rubble","seed-cluster","pebbles",
	"loose-stone","gravel","short-grass","seed-heads","coastal-scrub","shell-fragments",
	"tide-pool","puddle","seagrass","rooted-seaweed","submerged-rock","wood-fragments",
	"stepping-stones","moss-patch","leaf-mat","leaf-heap"]
const SUBMERGED = ["seagrass","rooted-seaweed","submerged-rock"]
# Empty slots leave room between plants and preserve the seeded offsets of adjacent stems.
const BEACH = [["shells","shell-fragments","pebbles"],["seaweed","shells",""],
	["driftwood","seaweed","shell-fragments"],["","","shells"],
	["pebbles","shells","seaweed"]]
const ROCK_SHORE = [["barnacle-rock","",""],["tide-pool","pebbles",""],
	["barnacle-rock","","shell-fragments"],["lichen-rock","",""],
	["boulder","lichen-rock","pebbles"]]
const BACKSHORE = [["coastal-scrub","short-grass","seed-heads"],
	["coastal-scrub","pebbles","shell-fragments"],["seed-heads","short-grass","lichen-rock"]]
const FOREST = [["fern","seed-cluster","leaf-pile"],["fallen-log","fern","mushrooms","leaf-mat"],
	["berry-bush","acorns","moss-patch"],["leaf-mat","short-grass","fern"],
	["mossy-rock","fern","mushrooms"],["bramble","seed-cluster","clover"],
	["leaf-heap","mushrooms","acorns"]]
const MEADOW = [["leafy-bush","clover","short-grass",""],
	["flowering-shrub","clover",""],["lichen-rock","short-grass","broadleaf-weed"],
	["leafy-bush","clover","pebbles"],["bramble","berry-bush","short-grass"],
	["flowering-shrub","seed-heads","","clover"],["coastal-scrub","","short-grass"],
	["lichen-rock","","broadleaf-weed"],["leafy-bush","wildflowers","short-grass","clover"]]
const EDGE = [["leafy-bush","fern","short-grass"],["berry-bush","clover","seed-cluster"],
	["bramble","flowering-shrub","short-grass"],["lichen-rock","fern","mushrooms"]]
const WET = [["mossy-rock","fern","moss-patch"],["reeds","","broadleaf-weed"],
	["puddle","moss-patch","short-grass"],["reeds","","fern"]]
const POND_FRINGE = [["reeds","moss-patch"],["fern","broadleaf-weed"],["reeds","short-grass"],
	["mossy-rock","fern"],["reeds","broadleaf-weed"]]
const STONY = [["boulder","pebbles","gravel"],["loose-stone","gravel","lichen-rock"],
	["lichen-rock","short-grass","pebbles"]]
const STONE_GROUND = [IslandGround.Kind.ROCK, IslandGround.Kind.GRAVEL, IslandGround.Kind.SHALE,
	IslandGround.Kind.OCHRE, IslandGround.Kind.CHALK, IslandGround.Kind.CINDER]
# Localized surface anchors take priority over ordinary undergrowth
# (30-bit priorities) within their one-cell planting neighbourhood.
const SURFACE_ANCHOR = 1 << 30
const OUTCROPS = {
	IslandGround.Kind.OCHRE: "sandstone",
	IslandGround.Kind.CHALK: "chalk",
	IslandGround.Kind.CINDER: "basalt",
}

const STONE_CHIPS = ["pebbles", "loose-stone", "gravel"]
const RUINS = [["pottery","masonry","rubble"],["wood-fragments","rubble","moss-patch"],
	["masonry","moss-patch","broadleaf-weed"],["moss-patch","pottery","clover"]]
const PATHSIDE = [["stepping-stones","short-grass","wood-fragments"],
	["pebbles","clover","broadleaf-weed"],["short-grass","seed-heads","loose-stone"]]
const SLOTS = [Vector2i.ZERO,Vector2i(2,1),Vector2i(-2,2),Vector2i(1,-2)]
# The first plant anchors the patch. Companions can trail to one side,
# curve around a clearing, or open into a fan.
const PLANT_GROUPS = [SLOTS,
	[Vector2i.ZERO,Vector2i(2,0),Vector2i(3,2),Vector2i(-2,1)],
	[Vector2i.ZERO,Vector2i(1,2),Vector2i(-1,3),Vector2i(-3,1)],
	[Vector2i.ZERO,Vector2i(-2,-1),Vector2i(2,-1),Vector2i(1,2)]]
const FRINGE_GROUPS = [
	[Vector2i.ZERO,Vector2i(-2,1),Vector2i(2,0),Vector2i(1,-2)],
	[Vector2i.ZERO,Vector2i(2,1),Vector2i(-2,0),Vector2i(-1,-2)]]
# A low plant at the foot of a taller one joins the two silhouettes. Leave
# space on one side of the pair, with a third plant just beyond the opening.
const TUFT_GROUPS = [
	[Vector2i.ZERO,Vector2i(1,1),Vector2i(-2,0),Vector2i(-1,-1)],
	[Vector2i.ZERO,Vector2i(-1,0),Vector2i(1,-1),Vector2i(-2,1)],
	[Vector2i.ZERO,Vector2i(0,1),Vector2i(2,1),Vector2i(1,2)]]
const SHORE_SLOTS = [Vector2i(-2,0),Vector2i.ZERO,Vector2i(2,0),Vector2i(3,1)]
const CREST_GROWTH = {
	WorldClimate.Region.EQUATORIAL: ["coastal-scrub", "beach-vine", "dune-grass"],
	WorldClimate.Region.SUBTROPICAL: ["dry-sage", "dune-grass", "dry-tussock"],
	WorldClimate.Region.TEMPERATE: ["coastal-scrub", "sea-thrift", "dune-grass"],
	WorldClimate.Region.COLD: ["heath", "sea-thrift", "dune-grass"],
	WorldClimate.Region.POLAR: ["cushion-plant", "saxifrage", "arctic-lichen"],
}
# A tall frond or flower head reads best against lower, simpler leaves.
# Keep a few quiet stretches of grass between the flowering patches.
const GROUNDCOVER = {
	"woodland": [["fern","moss-patch","broadleaf-weed","short-grass","clover"],
		["leaf-pile","moss-patch","clover","fern","moss-patch"],
		["short-grass","berry-bush","clover","short-grass","broadleaf-weed"]],
	"forest-edge": [["short-grass","fern","short-grass","clover"],
		["clover","wildflowers","flowering-shrub","short-grass","clover"]],
	"meadow": [["clover","wildflowers","wildflowers","short-grass"],["short-grass","short-grass","seed-heads","clover"]],
	"pathside": [["short-grass","clover","short-grass"],["wildflowers","broadleaf-weed","clover"]],
	"bedrock-edge": [["short-grass","clover","short-grass"],["moss-patch","pebbles","short-grass"]],
	"wetland": [["reeds","fern","reeds"],["moss-patch","broadleaf-weed","fern"]],
	"ruins": [["clover","broadleaf-weed","short-grass"],["moss-patch","wildflowers","clover"]]}
const PATCH_OFFSETS = [Vector2i(0,1),Vector2i(1,1),Vector2i(-1,0),Vector2i(-1,-1),
	Vector2i(2,1),Vector2i(2,2),Vector2i(-2,-1),Vector2i(3,2)]
const EDGE_DRIFT = [Vector2i(0,1),Vector2i(1,1),Vector2i(-1,1),Vector2i(1,0),
	Vector2i(-1,2),Vector2i(2,0),Vector2i(-2,2),Vector2i(3,-1)]
const CURVED_DRIFT = [Vector2i(1,0),Vector2i(1,-1),Vector2i(0,-2),Vector2i(-1,-2),
	Vector2i(2,1),Vector2i(2,2),Vector2i(-2,-1),Vector2i(-3,0)]
const FORKED_DRIFT = [Vector2i(-1,0),Vector2i(-2,1),Vector2i(1,1),Vector2i(-2,2),
	Vector2i(1,2),Vector2i(2,2),Vector2i(1,-1),Vector2i(0,-2)]
const PAIRED_DRIFT = [Vector2i(-1,0),Vector2i(1,2),Vector2i(-2,0),Vector2i(2,2),
	Vector2i(-1,-1),Vector2i(2,3),Vector2i(-3,-1),Vector2i(3,1)]
const COLONY_DRIFTS = [PATCH_OFFSETS, EDGE_DRIFT, CURVED_DRIFT, FORKED_DRIFT, PAIRED_DRIFT]
const BANK_DRIFT = [Vector2i(-1,1),Vector2i(2,0),Vector2i(1,-1),Vector2i(-2,0),Vector2i(3,1)]
const TREE_FOOT = [["fern","broadleaf-weed","moss-patch","short-grass"],
	["mushrooms","leaf-mat","fern"],["leafy-bush","short-grass","clover","broadleaf-weed"],
	["fallen-log","moss-patch","mushrooms","fern"],["mossy-rock","short-grass","clover","short-grass"],
	["moss-patch","berry-bush","clover","short-grass"]]
const SUNLIT_ROOTS = [["bramble","wildflowers","clover","short-grass"],
	["broadleaf-weed","flowering-shrub","clover","short-grass","wildflowers"],
	["berry-bush","clover","short-grass","broadleaf-weed"]]
const REGIONAL_KINDS = ["sandstone","chalk","basalt","tide-stone","marsh-rush","hibiscus","taro","pineapple","coconut-husks",
	"dune-grass","beach-vine","sea-thrift","ginger","tropical-fern","broadleaf-seedling","mangrove-seedling","sea-purslane","aloe","dry-tussock","dry-sage","dry-grass","strawflower","bilberry",
	"heath","cloudberry","bearberry","conifer-litter","arctic-lichen","cushion-plant","bedrock-slab","saxifrage","cottongrass","creeping-willow","acacia-pods","juniper-sprig"]
const RAINFOREST_GAP = [["broadleaf-seedling","broadleaf-weed","ginger"],
	["tropical-fern","broadleaf-seedling","fern"],["ginger","moss-patch","tropical-fern"],
	["fern","broadleaf-weed","fern"],["broadleaf-seedling","moss-patch","tropical-fern"]]
# Dense flecks of regeneration along a break in continuous canopy. The
# taller leaves sit at the treeline and a low fringe trails into sunlight.
const RAINFOREST_EDGE = [["leafy-bush","broadleaf-seedling","moss-patch","ginger"],
	["broadleaf-seedling","leafy-bush","tropical-fern","broadleaf-seedling"],
	["ginger","broadleaf-seedling","ginger","moss-patch"],["hibiscus","broadleaf-weed","tropical-fern"]]
const RAINFOREST_SHADE = [["tropical-fern","leaf-mat","fern","moss-patch"],
	["broadleaf-seedling","moss-patch","tropical-fern"],["fallen-log","mushrooms","moss-patch"],
	["leaf-pile","tropical-fern","broadleaf-seedling","moss-patch"]]
const RAINFOREST_BANK = [["tropical-fern","reeds","moss-patch"],["ginger","mossy-rock","fern"],
	["fern","tropical-fern","moss-patch","ginger"],["taro","moss-patch","taro","fern"]]
const PALM_FLOOR = [["coconut-husks","tropical-fern","moss-patch"],["coconut-husks","leaf-mat","broadleaf-weed"]]
const GARDEN_REMNANTS = [["pineapple","pottery","pineapple"],["hibiscus","wood-fragments","pineapple"]]
const DRY_WOOD = [["dry-tussock","seed-heads","dry-grass"],["dry-sage","dry-grass","dry-tussock"],
	["lichen-rock","dry-sage","pebbles"],["dry-tussock","dry-grass","loose-stone"],
	["aloe","loose-stone","dry-grass"]]
const DRY_BACKSHORE = [["coastal-scrub","dry-grass","pebbles"],["dry-tussock","dune-grass","dry-grass"],
	["dry-sage","loose-stone","dry-grass"],["aloe","dry-grass","pebbles"]]
const FLOWERING_GRASSLAND = [["dry-grass","seed-heads","strawflower"],
	["dry-tussock","strawflower",""],["dry-grass","strawflower","dry-sage"]]
const DRY_UNDER_CANOPY = [["leaf-mat","dry-sage","dry-grass"],["dry-grass","seed-heads","leaf-pile"],
	["dry-sage","seed-cluster","dry-grass"],["fallen-log","leaf-mat","broadleaf-weed"]]
const ACACIA_FLOOR = [["acacia-pods","leaf-mat","dry-grass"],["dry-sage","acacia-pods","dry-grass"],
	["fallen-log","leaf-mat","dry-grass"],["leaf-pile","dry-grass","dry-sage"]]
const JUNIPER_FLOOR = [["juniper-sprig","dry-grass","pebbles"],["dry-sage","juniper-sprig","dry-grass"],
	["juniper-sprig","lichen-rock","dry-sage"]]
const TAIGA_OPEN = [["short-grass","seed-heads","heath"],["lichen-rock","heath","short-grass"],
	["heath","short-grass","pebbles"],["heath","moss-patch","short-grass"],
	["bearberry","heath","loose-stone"]]
const TAIGA_ROCK = [["bedrock-slab","heath","pebbles"],["lichen-rock","moss-patch","short-grass"],
	["heath","loose-stone","moss-patch"]]
const TAIGA_WOOD = [["heath","conifer-litter","moss-patch"],["fern","mossy-rock","conifer-litter"],
	["fallen-log","mushrooms","moss-patch"],["berry-bush","moss-patch","heath"]]
const TAIGA_DAPPLED = [["bilberry","moss-patch","bilberry"],["heath","bilberry","conifer-litter"],
	["fallen-log","mushrooms","moss-patch"],["fern","mossy-rock","conifer-litter"]]
const TAIGA_WET = [["fern","moss-patch","short-grass"],["mossy-rock","fern","moss-patch"],
	["reeds","moss-patch","heath"]]
const TUNDRA = [["heath","cushion-plant","arctic-lichen"],["lichen-rock","arctic-lichen","cushion-plant"],
	["saxifrage","cushion-plant","heath"],["heath","loose-stone","saxifrage"],
	["bearberry","cushion-plant","arctic-lichen"]]
const TUNDRA_ROCK = [["bedrock-slab","arctic-lichen","cushion-plant"],["arctic-lichen","pebbles","lichen-rock"],
	["lichen-rock","cushion-plant","gravel"],["saxifrage","arctic-lichen","heath"],["bearberry","arctic-lichen","pebbles"]]
const TUNDRA_WET = [["cushion-plant","moss-patch","saxifrage"],["saxifrage","cushion-plant","heath"]]
const WILLOW_MARGIN = [["creeping-willow","heath","cushion-plant"],["creeping-willow","saxifrage","pebbles"]]
const SEDGE_BANK = [["cottongrass","moss-patch","heath"],["cottongrass","heath","moss-patch"]]
const ROOT_DIRECTIONS = [Vector2i(-1,0),Vector2i(-1,1),Vector2i(0,1),Vector2i(1,1),
	Vector2i(1,0),Vector2i(1,-1),Vector2i(0,-1),Vector2i(-1,-1)]
var world: WorldData
var field: IslandGround
var visuals: TileVisuals
var _ruins = {}
var _paths = {}
var _trees = {}
var _bedrock = {}
var _banks = {}
var _region = -1
var _local_climate: bool
var _allowed = {}

func _init(source: WorldData, habitat: IslandGround, library: TileVisuals) -> void:
	world = source
	field = habitat
	visuals = library
	# Filter the palette once across a uniform latitude band. Keep per-cell
	# decisions on the mixed woodland fringe and in the subtropical rain belt.
	_region = WorldClimate.Region.TEMPERATE
	if world.climate_enabled:
		var y = field.base.y + world.climate_offset.y
		var a = absf(WorldGeography.latitude(y))
		var b = absf(WorldGeography.latitude(y + IslandGround.GRID - 1))
		_region = WorldClimate.region_at(a)
		if WorldClimate.region_at(b) != _region or (minf(a,b) < WorldClimate.WOODLAND_BLEND.y and maxf(a,b) > WorldClimate.WOODLAND_BLEND.x):
			_region = -1
	_local_climate = _region == -1 or _region == WorldClimate.Region.SUBTROPICAL
	for kind in visuals.mesh_objects.detail_kinds:
		if _local_climate or kind_allowed(world,field.base,kind):
			_allowed[kind] = true

func near_ruins(p: Vector2i, reach: int = 5) -> bool:
	if reach == 5 and field.has_neighbourhood(p,reach): return (field._near_structures[field._index(p)] & IslandGround.Neighbour.RUINS) != 0
	var key = Vector3i(p.x,p.y,reach)
	if _ruins.has(key): return _ruins[key]
	var found = false
	for dy in range(-reach,reach+1):
		for dx in range(-reach,reach+1):
			if dx*dx+dy*dy > reach*reach: continue
			if field.has_layer(p+Vector2i(dx,dy),WorldTypes.Layer.FLOOR) or field.has_layer(p+Vector2i(dx,dy),WorldTypes.Layer.WALL):
				found = true
				break
		if found: break
	_ruins[key] = found
	return found

func near_path(p: Vector2i) -> bool:
	if field.has_neighbourhood(p,3): return field._trail(p) > .08 or (field._near_structures[field._index(p)] & IslandGround.Neighbour.PATH) != 0
	if _paths.has(p): return _paths[p]
	var found = field._trail(p) > .08
	if not found:
		for dy in range(-3,4):
			for dx in range(-3,4):
				if dx*dx+dy*dy <= 9 and field.has_layer(p+Vector2i(dx,dy),WorldTypes.Layer.PATH):
					found = true
					break
			if found: break
	_paths[p] = found
	return found

func tree_count(p: Vector2i) -> int:
	if _trees.has(p): return _trees[p]
	var count = field.tree_count(p,5,true)
	_trees[p] = count
	return count

func near_bedrock(p: Vector2i) -> bool:
	if _bedrock.has(p): return _bedrock[p]
	var found = false
	for d in [Vector2i.ZERO,Vector2i.LEFT*2,Vector2i.RIGHT*2,Vector2i.UP*2,Vector2i.DOWN*2]:
		if field.kind_at(p+d) in STONE_GROUND:
			found = true
			break
	_bedrock[p] = found
	return found

func body(p: Vector2i) -> int:
	var i = field._index(p)
	if i >= 0: return field._water_bodies[i]
	var owner = WorldData.chunk_at(p)
	if not world.chunks.has(owner): return WorldTypes.WaterBody.OCEAN
	var local = p-owner*32
	return world.chunks[owner].water_bodies[local.y*32+local.x]

func depth(p: Vector2i) -> float:
	return maxf(0.0,-world.elevation_at(p))

func near_bank(p: Vector2i) -> bool:
	if _banks.has(p): return _banks[p]
	var local = p-field.base
	if local.x >= 6 and local.y >= 6 and local.x < IslandGround.GRID-6 and local.y < IslandGround.GRID-6:
		return field._banks[local.y*IslandGround.GRID+local.x] != 0
	# Depth alone is insufficient in hand-authored islands with a flat seabed.
	# Leave the open sea clear; rooted details belong to small coastal shelves.
	for dy in range(-6,7):
		for dx in range(-6,7):
			if dx*dx+dy*dy > 36: continue
			var tile = field.tile_at(p+Vector2i(dx,dy))
			if tile >= 0 and tile != WorldTypes.Tile.WATER:
				_banks[p] = true
				return true
	_banks[p] = false
	return false

func rocky_coast(p: Vector2i) -> bool:
	var i = field._index(p)
	return i >= 0 and field.coast[i] <= 5 and field.tile_at(p) != WorldTypes.Tile.SAND and field.rock_potential(p) > .44

func _clear_shore_site(p: Vector2i, i: int) -> bool:
	if field.has_neighbourhood(p,1): return (field._detail_clearance[i] & IslandGround.Clearance.OBJECTS) != 0
	for dy in range(-1,2):
		for dx in range(-1,2):
			var q = p+Vector2i(dx,dy)
			if field.is_blocked(q): return false
	return true

func _open_site(i: int) -> bool:
	return i >= 0 and field._objects[i] == 0 and field._plants[i] != WorldTypes.Tile.TREE

func eligible(p: Vector2i, kind: String) -> bool:
	var i = field._index(p)
	return _open_site(i) and _fits(p,kind,i)

func _plant_at(p: Vector2i, kind: String, plants: Array) -> String:
	# A closed cell rejects every companion. Avoid choosing a species and
	# querying its local climate until we know there is space for it.
	var i = field._index(p)
	if not _open_site(i): return ""
	var plant = plant_for_site(p,kind,plants)
	return plant if _fits(p,plant,i) else ""

# A submerged sprite can cross a rounded corner even when its root is wet.
# Keep its footprint in one body of water, including diagonal neighbours.
func _water_footprint(p: Vector2i, water: int) -> bool:
	for offset in ROOT_DIRECTIONS:
		var cell: Vector2i = p + offset
		if field.tile_at(cell) != WorldTypes.Tile.WATER or body(cell) != water: return false
	return true

func _emergent_site(p: Vector2i, kind: String) -> bool:
	var water = body(p)
	var level = depth(p)
	if level <= 0.0: return false
	if level > (1.55 if kind == "tide-stone" else 1.1): return false
	if not _water_footprint(p, water): return false
	var grass = false
	var banks = 0
	var reach = 4
	if kind == "marsh-rush": reach = 2 if water == WorldTypes.WaterBody.POND else 3
	for d in IslandGround.OFFSETS:
		for steps in range(2, reach + 1):
			var tile = field.tile_at(p + d * steps)
			if tile == WorldTypes.Tile.WATER: continue
			if tile < 0: break
			banks += 1
			grass = grass or tile == WorldTypes.Tile.LAND
			if kind == "marsh-rush" and tile == WorldTypes.Tile.MUD: return true
			break
	if banks == 0: return false
	if kind == "marsh-rush":
		return water == WorldTypes.WaterBody.POND or (banks >= 2 and grass and field.rock_potential(p) < .4)
	return grass and field.rock_potential(p) > .44

func _fits(p: Vector2i, kind: String, i: int) -> bool:
	if not _allowed.has(kind) or not world.contains(p): return false
	if kind in ACCENTS and field.tree_count(p + Vector2i(0,2),1,true) > 0: return false
	if _local_climate and not kind_allowed(world,p,kind): return false
	if (kind == "driftwood" or kind == "tide-pool") and not _clear_shore_site(p,i): return false
	var tile = field._tiles[i]
	if kind in ["tide-stone", "marsh-rush"]:
		return tile == WorldTypes.Tile.WATER and _emergent_site(p, kind)
	if kind in SUBMERGED:
		if tile != WorldTypes.Tile.WATER or depth(p) < .35 or depth(p) > 8.0 or not near_bank(p): return false
		var water = body(p)
		if kind != "submerged-rock" and water != WorldTypes.WaterBody.OCEAN: return false
		if not _water_footprint(p, water): return false
		var slope = absf(world.elevation_at(p+Vector2i.RIGHT)-world.elevation_at(p+Vector2i.LEFT)) + absf(world.elevation_at(p+Vector2i.DOWN)-world.elevation_at(p+Vector2i.UP))
		return slope < 8.0 if kind == "seagrass" else (slope > .5 or field.rock_potential(p) > .40)
	if kind == "lily-pad":
		if tile != WorldTypes.Tile.WATER or body(p) != WorldTypes.WaterBody.POND or depth(p) > 1.65: return false
		for d in IslandGround.OFFSETS:
			if field.tile_at(p+d) != WorldTypes.Tile.WATER or body(p+d) != WorldTypes.WaterBody.POND: return false
		return true
	if tile not in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD,WorldTypes.Tile.SAND]: return false
	match kind:
		"dune-grass", "beach-vine", "sea-thrift":
			# Leave wet sand, tidal mud and the walking line open.
			return tile != WorldTypes.Tile.MUD and field.coast[i] >= 2 and field.coast[i] <= 6 \
				and field.pools[i] > 2 and field._trail(p) <= 0.45 and _clear_shore_site(p,i)
		"hibiscus":
			return tile == WorldTypes.Tile.LAND and field.coast[i] >= 2 and field.pools[i] > 2 and field.crowns[i] < 1.1 and field._trail(p) < 0.3
		"taro":
			return tile != WorldTypes.Tile.SAND and field.coast[i] > 4 and field.pools[i] <= 4 and field._trail(p) < 0.3
		"pineapple":
			return tile == WorldTypes.Tile.LAND and field.pools[i] > 3 and field.coast[i] > 3 and field.crowns[i] < 0.55 and field._trail(p) < 0.15 and near_ruins(p)
		"coconut-husks": return tree_count(p) > 0 and field._trail(p) < 0.3
		"ginger", "tropical-fern", "broadleaf-seedling": return tile != WorldTypes.Tile.SAND and field.coast[i] >= 3 and (tree_count(p) > 0 or field.pools[i] <= 5 or tile == WorldTypes.Tile.MUD)
		"fern", "mossy-rock", "moss-patch":
			return tile != WorldTypes.Tile.SAND and (field.pools[i] <= 5 or tree_count(p) > 0 or kind == "moss-patch" and near_ruins(p,2))
		"leaf-mat", "leaf-heap":
			return tile != WorldTypes.Tile.SAND and field.litter_amount(p) >= (.58 if kind == "leaf-heap" else .27) and field.litter_level >= (2 if kind == "leaf-heap" else 1)
		"leaf-pile", "acorns", "seed-cluster", "fallen-log", "stump", "mushrooms":
			return tile != WorldTypes.Tile.SAND and field.coast[i] >= 2 and tree_count(p) > 0 and (kind != "leaf-pile" or field.litter_level > 0)
		"aloe": return tile != WorldTypes.Tile.MUD and field.coast[i] >= 4 and field.pools[i] > 4 and field.crowns[i] < 0.7 and field._trail(p) < 0.30
		"dry-tussock", "dry-sage", "dry-grass": return tile != WorldTypes.Tile.MUD and field.coast[i] >= 3 and field.pools[i] >= 3
		"sandstone", "chalk", "basalt":
			return tile == WorldTypes.Tile.LAND and OUTCROPS.get(field._kinds[i]) == kind and field.crowns[i] < 0.6 and field._trail(p) < .15
		"pebbles", "loose-stone", "gravel", "stones", "boulder", "lichen-rock":
			return tile != WorldTypes.Tile.MUD and (field.coast[i] >= 2 or rocky_coast(p))
		"reeds":
			return tile != WorldTypes.Tile.SAND and field.pools[i] <= 3 and field.coast[i] >= 2
		"puddle":
			return field._kinds[i] == IslandGround.Kind.DAMP_SOIL and field.pools[i] == 2 and field.coast[i] >= 2
		"heath", "cushion-plant", "arctic-lichen", "bedrock-slab", "saxifrage": return tile == WorldTypes.Tile.LAND and field.coast[i] >= 2
		"mangrove-seedling", "sea-purslane": return tile == WorldTypes.Tile.MUD and WorldClimate.tree_species(world,p) == "mangrove"
		"strawflower": return _strawflower_site(p)
		"acacia-pods", "juniper-sprig": return tile == WorldTypes.Tile.LAND and tree_count(p) > 0 and field._trail(p) < 0.30
		"creeping-willow": return _willow_margin(p)
		"conifer-litter": return tile == WorldTypes.Tile.LAND and tree_count(p) > 0
		"bilberry": return _bilberry_site(p)
		"cottongrass": return _sedge_bank(p)
		"cloudberry": return field.pools[i] >= 2 and field.pools[i] <= 8 and field.coast[i] > 5 and field.crowns[i] < 0.6 and field._trail(p) < 0.15
		"bearberry": return tile == WorldTypes.Tile.LAND and field.pools[i] > 4 and field.coast[i] > 3 and field.crowns[i] < 0.7
		"shells", "seaweed", "driftwood", "shell-fragments":
			return field.coast[i] >= 2 and field.coast[i] <= 5 and (tile == WorldTypes.Tile.SAND or field.coast[i] <= 3)
		"barnacle-rock", "tide-pool":
			return rocky_coast(p) and field.coast[i] >= (2 if kind == "tide-pool" else 1)
		"pottery", "masonry", "rubble", "wood-fragments": return near_ruins(p) or near_path(p)
		"stepping-stones": return field.coast[i] >= 2 and near_path(p)
		"coastal-scrub": return tile != WorldTypes.Tile.MUD and field.coast[i] >= 3
		"sapling": return WoodlandDetails.eligible(world,p,kind,visuals,field)
	return tile == WorldTypes.Tile.LAND and field.coast[i] >= 3 and field.pools[i] >= 2

static func kind_allowed(source: WorldData, cell: Vector2i, kind: String) -> bool:
	var region = WorldClimate.Region.TEMPERATE
	if source.climate_enabled:
		region = WorldClimate.woodland_region(cell + source.climate_offset,source.climate_seed)
	if kind in ["tide-stone","sandstone","chalk","basalt"]: return true
	if kind in ["marsh-rush","dune-grass"]: return region != WorldClimate.Region.POLAR
	if kind == "sea-thrift": return region in [WorldClimate.Region.TEMPERATE,WorldClimate.Region.COLD]
	if region == WorldClimate.Region.TEMPERATE: return kind not in REGIONAL_KINDS
	if kind in REGIONAL_KINDS:
		match kind:
			"tropical-fern","broadleaf-seedling","ginger","mangrove-seedling","sea-purslane","beach-vine": return region in [WorldClimate.Region.EQUATORIAL,WorldClimate.Region.SUBTROPICAL]
			"hibiscus","taro","pineapple","coconut-husks":
				return region == WorldClimate.Region.EQUATORIAL or (region == WorldClimate.Region.SUBTROPICAL \
					and WorldClimate.moisture_at(Vector2(cell + source.climate_offset),source.climate_seed) >= WorldClimate.DRY_WOODLAND_MOISTURE)
			"dry-tussock","dry-sage","dry-grass": return region == WorldClimate.Region.SUBTROPICAL
			"aloe","strawflower","acacia-pods","juniper-sprig":
				return region == WorldClimate.Region.SUBTROPICAL and WorldClimate.moisture_at(Vector2(cell + source.climate_offset),source.climate_seed) < WorldClimate.DRY_WOODLAND_MOISTURE
			"arctic-lichen","cushion-plant","saxifrage","creeping-willow": return region == WorldClimate.Region.POLAR
			"conifer-litter","bilberry": return region == WorldClimate.Region.COLD
			"heath","bedrock-slab","cottongrass","cloudberry","bearberry": return region >= WorldClimate.Region.COLD
	if kind in ["acorns","sapling","bramble","berry-bush"]: return false
	if region >= WorldClimate.Region.COLD and kind in ["lily-pad",
			"seagrass","leaf-heap","leaf-mat","leaf-pile","broadleaf-weed","flowering-shrub",
			"leafy-bush","clover","wildflowers"]: return false
	if region == WorldClimate.Region.POLAR and kind in ["fallen-log","stump","mushrooms","reeds","seed-cluster",
			"berry-bush","coastal-scrub","fern","seed-heads","short-grass"]: return false
	return true

func plant_for_site(p: Vector2i, kind: String, habitat_plants: Array = []) -> String:
	# The low bank carries broad leaves in sheltered, wet ground. Reeds
	# still mark the waterline and the lighter fern fringes stay outside it.
	if habitat_plants == RAINFOREST_BANK and kind == "fern":
		var i = field._index(p)
		if i >= 0 and field.pools[i] <= 3 and field.coast[i] > 4 and field.crowns[i] < 1.5: return "taro"
	# One patch can cross the edge of two overlapping crowns. Resolve both
	# its lead plants and its smaller companions at their own rooted cells.
	if (habitat_plants == RAINFOREST_GAP or habitat_plants == RAINFOREST_SHADE) and kind in ["ginger","broadleaf-seedling","tropical-fern","fern"]:
		var index = field._index(p)
		if index < 0: return ""
		# At the sunlit end of a patch, small blossoms and new leaves take
		# over from the shaded fronds. Pond margins stay fern beds.
		if habitat_plants == RAINFOREST_GAP and field.crowns[index] < 0.35 \
				and field.pools[index] > 5 and field.tile_at(p) == WorldTypes.Tile.LAND:
			var fringe = field.crowns[index] > 0.0
			if kind == "fern": return "flowering-shrub" if fringe else "wildflowers"
			if kind == "tropical-fern": return "broadleaf-weed" if fringe else "short-grass"
		if habitat_plants == RAINFOREST_GAP and field.crowns[index] >= 2.0:
			if kind == "broadleaf-seedling": return "moss-patch"
			if kind == "ginger": return "tropical-fern"
		elif habitat_plants == RAINFOREST_SHADE and field.crowns[index] < 2.0 and kind == "tropical-fern":
			return "broadleaf-seedling"
	if not world.climate_enabled: return kind
	# Meadow and woodland groups also reach the savanna. Keep green plants
	# on damp banks, and let the same slots turn to sage and flowers inland.
	if habitat_plants.is_empty() and _local_climate and kind in ["leafy-bush", "wildflowers", "clover", "mushrooms"]:
		var i = field._index(p)
		if i >= 0 and field.pools[i] > 4 and field.tile_at(p) == WorldTypes.Tile.LAND \
				and _understory(p, "woodland") == DRY_UNDER_CANOPY:
			match kind:
				"leafy-bush": return "dry-sage"
				"wildflowers": return "strawflower" if _strawflower_site(p) else "dry-grass"
				"mushrooms": return "leaf-pile"
				"clover": return "dry-grass"
	if kind != "berry-bush": return kind
	# The same shrub slot occurs in several older planting groups. Use the
	# light and moisture at its actual root when the site has regional flora.
	match _understory(p, "woodland"):
		RAINFOREST_SHADE, RAINFOREST_BANK: return "tropical-fern"
		RAINFOREST_GAP: return "ginger" if tree_count(p) > 0 else "leafy-bush"
		DRY_UNDER_CANOPY: return "dry-sage"
		TAIGA_DAPPLED: return "bilberry"
		TAIGA_WOOD:
			var index = field._index(p)
			return "fern" if index >= 0 and field.crowns[index] >= 1.0 else "heath"
		TUNDRA: return ""
	return kind

func _region_here(cell: Vector2i) -> int:
	if _region >= 0: return _region
	return WorldClimate.woodland_region(cell + world.climate_offset, world.climate_seed)

func _understory(p: Vector2i, habitat: String, floor_offset := Vector2i.ZERO) -> Array:
	if _region == WorldClimate.Region.TEMPERATE: return []
	var cell = p + world.climate_offset
	match _region_here(p):
		WorldClimate.Region.EQUATORIAL: return _rainforest_plants(p+floor_offset,habitat)
		WorldClimate.Region.SUBTROPICAL:
			if WorldClimate.moisture_at(Vector2(cell),world.climate_seed) >= WorldClimate.DRY_WOODLAND_MOISTURE: return _rainforest_plants(p+floor_offset,habitat)
			if habitat in ["meadow","forest-edge"] and _strawflower_site(p) and IslandGround.noise_at(p,37181,13,world.world_seed) > 0.12:
				return FLOWERING_GRASSLAND
			if habitat == "tree-foot":
				match WorldClimate.tree_species(world,p):
					"acacia": return ACACIA_FLOOR
					"juniper": return JUNIPER_FLOOR
			if habitat in ["tree-foot","woodland"]: return DRY_UNDER_CANOPY
			if habitat == "backshore": return DRY_BACKSHORE
			return [] if habitat == "wetland" else DRY_WOOD
		WorldClimate.Region.COLD:
			if habitat == "wetland" and _sedge_bank(p): return SEDGE_BANK
			if habitat == "wetland": return TAIGA_WET
			if habitat == "bedrock-edge": return TAIGA_ROCK
			if habitat in ["forest-edge","woodland","tree-foot"] and _bilberry_site(p+floor_offset): return TAIGA_DAPPLED
			if habitat in ["woodland","tree-foot"]: return TAIGA_WOOD
			return TAIGA_OPEN
		WorldClimate.Region.POLAR:
			if habitat == "wetland" and _sedge_bank(p): return SEDGE_BANK
			if habitat in ["meadow","bedrock-edge","wetland"] and _willow_margin(p): return WILLOW_MARGIN
			if habitat == "bedrock-edge": return TUNDRA_ROCK
			if habitat == "wetland": return TUNDRA_WET
			return TUNDRA
	return []

func _sedge_bank(p: Vector2i) -> bool:
	var i = field._index(p)
	if i < 0 or field.tile_at(p) not in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]: return false
	return field.pools[i] >= 1 and field.pools[i] <= 4 and field.coast[i] > 5 and field.crowns[i] < 0.35 and field._trail(p) < 0.15

func _willow_margin(p: Vector2i) -> bool:
	var i = field._index(p)
	if i < 0: return false
	var distance = field.pools[i]
	if distance < 3 or distance > 9 or field.coast[i] <= 5 or field.tile_at(p) != WorldTypes.Tile.LAND or field._trail(p) >= 0.15: return false
	# Moist hollows extend farther from the fresh bank than exposed ground.
	var reach = 7.0 + 4.0 * IslandGround.noise_at(p, 73853, 12, world.world_seed)
	return distance <= reach

func _strawflower_site(p: Vector2i) -> bool:
	var i = field._index(p)
	if i < 0 or field.tile_at(p) != WorldTypes.Tile.LAND: return false
	return field.coast[i] >= 5 and field.pools[i] >= 4 and field.crowns[i] < 0.3 and field._trail(p) < 0.1 and field.kind_at(p) in [IslandGround.Kind.MEADOW, IslandGround.Kind.DRY]

func _bilberry_site(p: Vector2i) -> bool:
	var i = field._index(p)
	if i < 0 or field.tile_at(p) != WorldTypes.Tile.LAND: return false
	return field.coast[i] >= 2 and field.pools[i] >= 2 and field.crowns[i] > 0.0 and field.crowns[i] < 1.0

func _rainforest_plants(p: Vector2i, habitat: String) -> Array:
	if habitat == "wetland": return RAINFOREST_BANK
	if habitat in ["tree-foot","woodland"]:
		# A tree can shade the pond margin. Let the plants at its feet
		# continue the same bank as the neighbouring wetland colony.
		var i = field._index(p)
		if i >= 0 and field.pools[i] <= 4: return RAINFOREST_BANK
		# A planting on the open side of a tree receives more light than
		# one beneath overlapping crowns on the opposite side.
		if i >= 0 and field.crowns[i] < 2.0: return RAINFOREST_GAP
		return RAINFOREST_SHADE
	return RAINFOREST_GAP

func _fringe_turn(center: Vector2i, habitat: String, fallback: int) -> int:
	# Positive Y in each layout points toward the clearing or the drier bank.
	var gradient = Vector2.ZERO
	for step in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
		for distance in [1, 3]:
			var i = field._index(center + step * distance)
			if i < 0: continue
			var sample: float
			match habitat:
				"forest-edge": sample = -field.crowns[i]
				"upper-beach": sample = field.coast[i]
				_: sample = minf(12.0, field.pools[i])
			gradient += Vector2(step) * (sample / distance)
	if gradient.length_squared() < 0.01: return fallback
	if absf(gradient.y) >= absf(gradient.x): return 0 if gradient.y > 0.0 else 2
	return 3 if gradient.x > 0.0 else 1

func _group(center: Vector2i, family: Array, group: Vector2i, habitat: String, area: Rect2i, result: Array[Dictionary]) -> void:
	var key = WorldTypes.coordinate_hash(center.x,center.y,world.world_seed+61987)
	var plants = _understory(center,habitat)
	var open_cover = 1.0
	if not plants.is_empty() and habitat in ["forest-edge","woodland","meadow","bedrock-edge","wetland","backshore"]:
		if plants in [TUNDRA,TUNDRA_ROCK,TUNDRA_WET,DRY_WOOD,TAIGA_OPEN,TAIGA_ROCK]:
			# Open ground has longer breaks between colonies. Cold heath
			# thickens beside rock and shallow hollows, where roots have shelter.
			var patch = IslandGround.noise_at(center, 79111, 19, world.world_seed)
			if plants in [TAIGA_OPEN,TAIGA_ROCK,TUNDRA_ROCK]:
				patch += 0.14 * (1.0 - absf(field.rock_potential(center) - 0.56) * 2.0)
			open_cover = smoothstep(-0.20, 0.24, patch)
			var minimum = 0.38 if plants == TAIGA_OPEN else 0.16
			if plants in [TAIGA_ROCK, TUNDRA_ROCK]: minimum = 0.58
			elif plants == DRY_WOOD: minimum = 0.73
			elif plants == TUNDRA: minimum = 0.50
			var chance = lerpf(minimum, 1.0, open_cover)
			if float((key >> 4) & 255) / 255.0 > chance: return
		family = plants[(key >> 19) % plants.size()]
	var forest_margin = plants == RAINFOREST_GAP and habitat == "forest-edge" and tree_count(center) >= 3
	if habitat == "ruins" and plants == RAINFOREST_GAP and (key & 16) == 0:
		# A few former garden plants survive among the pots at a ruined wall.
		family = GARDEN_REMNANTS[(key >> 9) % GARDEN_REMNANTS.size()]
	elif forest_margin:
		family = RAINFOREST_EDGE[(key >> 9) % RAINFOREST_EDGE.size()]
	var turn = key%4
	var search = area.grow(2)
	var coastal = habitat in ["wrack-line","rocky-shore"]
	var regional_fringe = not plants.is_empty() and habitat in ["forest-edge", "wetland"]
	var tuft = habitat in ["meadow","bedrock-edge","backshore","forest-edge"] and \
		plants in [TAIGA_OPEN, TAIGA_ROCK, TUNDRA, TUNDRA_ROCK, DRY_WOOD, DRY_BACKSHORE, FLOWERING_GRASSLAND]
	# Tuck the lower leaves against a taller plant. The gaps between clumps
	# are intentional, especially where a forest edge opens onto grass.
	if plants == RAINFOREST_GAP or (plants.is_empty() and habitat in ["meadow","forest-edge","woodland"]):
		tuft = forest_margin or (key & 8) != 0 or "ginger" in family or "pineapple" in family or "wildflowers" in family or "flowering-shrub" in family
	# Slim flower stalks grow out of grass. Keep the pair together rather
	# than searching several cells away for an isolated seed head.
	if plants in [TAIGA_OPEN, DRY_WOOD, FLOWERING_GRASSLAND] and "seed-heads" in family:
		tuft = true
	var cushions = plants in [TUNDRA, TUNDRA_ROCK]
	var group_slots: Array = SLOTS
	if coastal:
		group_slots = SHORE_SLOTS
		# The shore tangent arranges debris in short interrupted waterline bands.
		# It follows the same bank-distance field on either side of a chunk seam.
		var gradient = Vector2i.ZERO
		for d in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
			var i = field._index(center+d)
			if i >= 0: gradient += d * int(field.coast[i])
		if gradient != Vector2i.ZERO: turn = 1 if absi(gradient.x) > absi(gradient.y) else 0
	elif tuft:
		if regional_fringe: turn = _fringe_turn(center, habitat, turn)
		if cushions:
			# Two shoots share a root pocket, turning a quarter or three
			# eighths of a circle apart. Neither continues a straight row.
			var side = (key >> 5) & 7
			var gap = 2 + ((key >> 9) & 1)
			group_slots = [Vector2i.ZERO, ROOT_DIRECTIONS[side], ROOT_DIRECTIONS[(side + gap) & 7]]
		else:
			group_slots = TUFT_GROUPS[(key >> 5) % TUFT_GROUPS.size()]
	elif regional_fringe:
		turn = _fringe_turn(center, habitat, turn)
		group_slots = FRINGE_GROUPS[(key >> 13) & 1]
	elif habitat in ["meadow","woodland","forest-edge","backshore","wetland","bedrock-edge"]:
		group_slots = PLANT_GROUPS[(key >> 13) & 3]
	var planted: Array[Vector2i] = []
	var colony_center = center
	for n in range(family.size()):
		var kind: String = family[n]
		if not visuals.mesh_objects.detail_kinds.has(kind): continue
		var slot: Vector2i = group_slots[n % group_slots.size()]
		for rotation in range(turn): slot = Vector2i(-slot.y,slot.x)
		# A tuft can end at a trail or a tree. Searching beyond the obstacle
		# for a spare cell breaks the group into isolated dots.
		for attempt in range(1 if tuft else 5):
			var sample_key = WorldTypes.coordinate_hash(center.x,center.y,world.world_seed+61987+n*311+attempt*137)
			var offset = Vector2i(int(sample_key%3)-1,int((sample_key>>7)%3)-1) * attempt
			var p = center+slot+offset
			if not search.has_point(p): continue
			var plant = _plant_at(p,kind,plants)
			if plant.is_empty(): continue
			if tuft:
				if field._trail(p) > 0.45: continue
				result.append(_colony(p,plant,group,habitat,key))
			else:
				result.append(_proposal(p,plant,group,habitat))
			if not plants.is_empty() and planted.is_empty() and (p - center).length_squared() <= 4:
				colony_center = p
			planted.append(p)
			break
	if not GROUNDCOVER.has(habitat): return
	var fertility = IslandGround.noise_at(center,37181,13,world.world_seed)
	var abundance = smoothstep(-0.15,0.22,fertility)
	# Interleave offsets when a colony is split into two clumps, so both
	# sides can establish even when the site admits only a few companions.
	var slots: Array = COLONY_DRIFTS[(key >> 22) % COLONY_DRIFTS.size()]
	if regional_fringe: slots = EDGE_DRIFT if key & 32 else CURVED_DRIFT
	if open_cover < 1.0:
		abundance *= lerpf(0.40, 1.0, open_cover)
	var count = roundi(slots.size() * abundance)
	var companions: Array = GROUNDCOVER[habitat][(key >> 8) % GROUNDCOVER[habitat].size()]
	var companion_phase = key >> 17
	var bank_bend = 1
	if plants.is_empty() and habitat in ["meadow","forest-edge"] and ("leafy-bush" in family or "bramble" in family):
		# Lower leaves cluster around the shrub, then taper into the clearing.
		count = maxi(count, 3)
		companions = ["broadleaf-weed","short-grass","broadleaf-weed","clover"]
	elif not plants.is_empty():
		match plants:
			SEDGE_BANK:
				count = clampi(count, 3, 5)
				# Sedge shoots flank the parent. Moss and heath occupy the outer ends.
				companions = ["cottongrass","cottongrass","cloudberry","heath","moss-patch"]
				companion_phase = 0
				slots = BANK_DRIFT
				# Bend the short side into the wet belt so the shoots sit at
				# different distances from the water. The long axis follows the bank.
				bank_bend = -1 if field.pools[field._index(center)] > 2 else 1
			TUNDRA,TUNDRA_ROCK,TUNDRA_WET:
				count = maxi(2, ceili(count * 0.54))
				# Low cushions gather in sheltered hollows and on the lee
				# side of a rock. Keep the exposed gravel between them open.
				if plants != TUNDRA_WET and open_cover > 0.54: count = maxi(count, 4)
				if plants == TUNDRA_WET:
					count = maxi(count, 2)
					companions = ["saxifrage","moss-patch","cushion-plant","cloudberry"]
				elif plants == TUNDRA_ROCK:
					count = maxi(count, 2)
					companions = ["arctic-lichen","cushion-plant","heath","pebbles","gravel"]
				elif "saxifrage" in family:
					companions = ["saxifrage","cushion-plant","saxifrage","heath"]
				else:
					companions = ["arctic-lichen","cushion-plant","heath","loose-stone"]
			TAIGA_ROCK:
				count = clampi(count, 2, 5)
				companions = ["moss-patch","heath","short-grass","pebbles","moss-patch"]
			TAIGA_OPEN:
				if open_cover > 0.36: count = maxi(count, 4)
				if "lichen-rock" in family:
					companions = ["moss-patch","pebbles","short-grass","heath","moss-patch"]
				elif "seed-heads" in family:
					companions = ["short-grass","short-grass","heath","short-grass"]
				else:
					companions = ["heath","short-grass","moss-patch","loose-stone","short-grass"]
			TAIGA_WOOD:
				companions = ["moss-patch","conifer-litter","fern","moss-patch"]
			TAIGA_DAPPLED:
				# A spruce edge has a leafy fringe and a quieter floor at logs.
				# Resolve each plant against the shade at its own cell below.
				if "bilberry" in family:
					companions = ["moss-patch","bilberry","heath","conifer-litter","moss-patch","heath"]
				elif "fallen-log" in family:
					companions = ["moss-patch","conifer-litter","mushrooms","moss-patch"]
				else:
					companions = ["fern","moss-patch","heath","conifer-litter"]
			TAIGA_WET:
				companions = ["moss-patch","cloudberry","short-grass","reeds"]
			DRY_BACKSHORE:
				count = clampi(count, 2, 4)
				companions = ["dry-grass","dune-grass","dry-tussock","pebbles"]
			DRY_WOOD:
				count = maxi(count, 3 if open_cover > 0.4 else 2)
				companions = ["dry-grass","pebbles","dry-tussock","dry-grass"] if "dry-sage" in family else ["dry-grass","dry-tussock","seed-heads","dry-grass"]
			FLOWERING_GRASSLAND:
				count = mini(count, 6)
				companions = ["dry-grass","strawflower","dry-grass","seed-heads","strawflower","dry-tussock"]
			DRY_UNDER_CANOPY:
				companions = ["dry-grass","leaf-mat","dry-sage","dry-grass"]
			WILLOW_MARGIN:
				count = mini(count, 4)
				companions = ["cushion-plant","creeping-willow","heath","cloudberry"]
			RAINFOREST_SHADE:
				count = maxi(count, 3)
				companions = ["tropical-fern","moss-patch","tropical-fern","leaf-mat"]
				if "fallen-log" in family: companions = ["mushrooms","moss-patch","fern","tropical-fern"]
			RAINFOREST_BANK:
				count = maxi(count, 3)
				companions = ["tropical-fern","moss-patch","fern","reeds","taro"]
			RAINFOREST_GAP:
				count = clampi(count, 3, 6)
				if forest_margin:
					# Group the young leaves in uneven arcs. Clearings and
					# lone trees keep their sparse, low native wildflowers.
					companions = ["leafy-bush","broadleaf-weed","broadleaf-seedling","short-grass","broadleaf-weed"]
					count = clampi(count + 2, 5, 8)
				elif "ginger" in family:
					companions = ["broadleaf-weed","ginger","fern","moss-patch","broadleaf-weed"]
				else:
					companions = ["tropical-fern","broadleaf-seedling","moss-patch","fern","broadleaf-weed"]
	# Cushions form a mat against exposed stone. On open heath,
	# shoots have space to trail away from the centre.
	var mat = cushions and (plants == TUNDRA_ROCK or open_cover < 0.65)
	var step = ((key >> 5) & 7) | 1 # An odd step visits each neighbour once.
	for i in range(count):
		var offset: Vector2i = ROOT_DIRECTIONS[((key >> 12) + step * i) & 7] if mat else slots[i]
		offset.y *= bank_bend
		if key & 16: offset.x = -offset.x
		for rotation in range(turn): offset = Vector2i(-offset.y,offset.x)
		var p = colony_center + offset
		var kind: String = companions[(i + companion_phase) % companions.size()]
		if not area.has_point(p) or p in planted: continue
		kind = _plant_at(p,kind,plants)
		if kind.is_empty(): continue
		if field._trail(p) > 0.45: continue
		result.append(_colony(p,kind,group,habitat,key))

# Flowering drifts congregate on the fertile side of a clearing. Their
# long direction follows a local contour rather than the chunk grid.
const District = TerrainHabitat.District
const SUNNY = [
	["hibiscus","leafy-bush","broadleaf-weed","wildflowers","short-grass"],
	["dry-tussock","dry-sage","strawflower","dry-grass","seed-heads"],
	["wildflowers","clover","short-grass","flowering-shrub","wildflowers","seed-heads","clover"],
	["heath","bearberry","short-grass","seed-heads","short-grass"],
	["saxifrage","cushion-plant","heath","arctic-lichen","cushion-plant"],
]
const SWALE = [
	["taro","ginger","broadleaf-weed","tropical-fern","leafy-bush"],
	["reeds","short-grass","broadleaf-weed","fern","short-grass"],
	["reeds","fern","wildflowers","broadleaf-weed","short-grass"],
	["cottongrass","heath","cloudberry","short-grass","moss-patch"],
	["cottongrass","cloudberry","cushion-plant","heath","creeping-willow"],
]
# Dry inland hollows collect enough moisture for grass. Keep the
# waterside mix for hollows that actually contain a pond or stream.
const DRY_SWALE = ["dry-tussock","short-grass","dry-grass","dry-sage","dry-grass","short-grass"]
# Broad, exposed slopes carry low lichen and a few pebbles. Heath
# and fruiting stems spread into the deeper turf. Let the wet fringe
# keep its own willow and sedge, with heath mats farther from the water.
const LICHEN_DRIFT = ["arctic-lichen","pebbles","lichen-rock","arctic-lichen","cushion-plant"]
const BERRY_DRIFT = ["arctic-lichen","heath","bearberry","cushion-plant","heath","arctic-lichen"]
const HEATH_DRIFT = ["cushion-plant","arctic-lichen","heath","saxifrage","heath","cushion-plant"]
const SWEEP = [
	[Vector2i.ZERO,Vector2i(-1,1),Vector2i(2,0),Vector2i(-2,1),Vector2i(1,1),
		Vector2i(2,1),Vector2i(-3,0),Vector2i(3,-1),Vector2i(-3,-1),Vector2i(4,-1)],
	[Vector2i.ZERO,Vector2i(1,0),Vector2i(-2,-1),Vector2i(-1,0),Vector2i(1,1),
		Vector2i(1,2),Vector2i(-2,0),Vector2i(2,2),Vector2i(-3,-2),Vector2i(2,3)],
]

func _drift(center: Vector2i, i: int, key: int, group: Vector2i, area: Rect2i, result: Array[Dictionary]) -> bool:
	var district = field.district_at(center)
	if district != District.DOWNS and district != District.FEN: return false
	if field.crowns[i] > .55 or field.coast[i] <= 5 or field.pools[i] <= 1: return false
	var growth = IslandGround.noise_at(center,37181,13,world.world_seed)
	if growth + float((key >> 21) & 31) / 112.0 < .025: return false
	var region = _region_here(center)
	var low = district == District.FEN
	if region == WorldClimate.Region.SUBTROPICAL and WorldClimate.moisture_at(Vector2(center + world.climate_offset),world.climate_seed) >= WorldClimate.DRY_WOODLAND_MOISTURE:
		region = WorldClimate.Region.EQUATORIAL
	var species: Array = []
	var shape: Array = SWEEP[(key >> 7) & 1]
	var count = clampi(roundi(7.0 + growth * 10.0), 4, shape.size())
	if low and region == WorldClimate.Region.SUBTROPICAL and field.pools[i] > 5:
		species = DRY_SWALE
	elif region == WorldClimate.Region.POLAR:
		if low:
			if field.pools[i] > 7: species = HEATH_DRIFT
		elif growth < 0.04 and field.rock_potential(center) > 0.60: species = LICHEN_DRIFT
		elif growth < 0.14: species = BERRY_DRIFT
	if species.is_empty():
		species = SWALE[region] if low else SUNNY[region]
	else:
		shape = [Vector2i.ZERO] + COLONY_DRIFTS[(key >> 7) % COLONY_DRIFTS.size()]
		count = mini(count, species.size())
	var bend = _fringe_turn(center,"wetland",key & 3) if low and field.pools[i] <= 5 else (key >> 8) & 3
	var habitat = "swale" if low else "flower-meadow"
	var established = false
	for n in range(count):
		var offset: Vector2i = shape[n]
		if key & 64: offset.x = -offset.x
		for turn in range(bend): offset = Vector2i(-offset.y,offset.x)
		var p = center + offset
		# A little field of flowers should read as a bank, even if two
		# neighbouring patches meet. Leave quiet blades between blossoms.
		var kind: String = species[(n + (key >> 12)) % species.size()]
		if kind in ["wildflowers","flowering-shrub"] and (key & (1 << (n+10))) != 0:
			kind = "seed-heads" if n & 1 else "clover"
		if not eligible(p,kind) or field._trail(p) > 0.30: continue
		established = true
		if area.has_point(p): result.append(_colony(p,kind,group,habitat,key))
	return established

# Follow the exposed stratum across the slope. A ledge has a larger
# shoulder and a scattering of broken material on the downhill side.
func _ledge(p: Vector2i, i: int, key: int, area: Rect2i, result: Array[Dictionary]) -> bool:
	var material: int = field._kinds[i]
	var kind: String = OUTCROPS[material]
	if not eligible(p, kind): return false
	var steepest := -INF
	var downhill := Vector2i.ZERO
	for step in IslandGround.OFFSETS:
		var drop: float = field.heights[i] - field.heights[i + step.x + step.y * IslandGround.GRID]
		if drop > steepest:
			steepest = drop
			downhill = step
	var along := Vector2i(downhill.y, -downhill.x)
	if key & 16: along = -along
	if area.has_point(p): result.append(_colony(p,kind,p,"outcrop",key))
	var foot := p + downhill
	if key & 256: foot += along
	var debris: String = STONE_CHIPS[(key >> 22) % STONE_CHIPS.size()]
	if area.has_point(foot) and field.tile_at(foot) == WorldTypes.Tile.LAND and eligible(foot,debris) and field._trail(foot) < .1:
		result.append(_colony(foot,debris,p,"outcrop",key))
	if key & 128:
		var edge: Vector2i = p + along - downhill * ((key >> 9) & 1)
		var lichen := "lichen-rock" if tree_count(p) > 0 else "stones"
		if area.has_point(edge) and field.kind_at(edge) == material and eligible(edge,lichen) and field._trail(edge) < .1:
			result.append(_colony(edge,lichen,p,"outcrop",key))
	return true

func proposals(coords: Vector2i) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var area = Rect2i(coords*32-Vector2i.ONE*HALO,Vector2i.ONE*(32+HALO*2))
	# The colony may follow a rooted lead up to two cells from its anchor.
	var base_anchors = area.grow(4)
	var anchors = area.grow(5) if world.climate_enabled else base_anchors
	var first = Vector2i(WorldTypes.floor_div(anchors.position.x,BLOCK),WorldTypes.floor_div(anchors.position.y,BLOCK))
	var last = Vector2i(WorldTypes.floor_div(anchors.end.x,BLOCK),WorldTypes.floor_div(anchors.end.y,BLOCK))
	for by in range(first.y,last.y+1):
		for bx in range(first.x,last.x+1):
			var key = WorldTypes.coordinate_hash(bx,by,world.world_seed+160087)
			# All six rows can host the leading plant. Leaving the first two
			# empty lines up isolated flowers across neighbouring colonies.
			var center = Vector2i(bx * BLOCK + key % BLOCK, by * BLOCK + (key >> 5) % BLOCK)
			var i = field._index(center)
			if not anchors.has_point(center) or i < 0 or field.land[i] == 0: continue
			if not base_anchors.has_point(center):
				if WorldClimate.woodland_region(center+world.climate_offset,world.climate_seed) == WorldClimate.Region.TEMPERATE:
					continue
			var families = MEADOW
			var habitat = "meadow"
			var density = .76
			if field.coast[i] <= 5:
				var rocky = rocky_coast(center)
				families = ROCK_SHORE if rocky else BEACH
				habitat = "rocky-shore" if rocky else "wrack-line"
				density = .82
				# Long stretches stay quiet; sheltered debris/rock pockets have
				# several related details instead of uniform scatter everywhere.
				var pocket = IslandGround.noise_at(center,64039,28,world.world_seed)
				density *= lerpf(.35,1.0,smoothstep(-.10,.20,pocket))
			elif near_ruins(center):
				families = RUINS; habitat = "ruins"; density = .85
			elif near_path(center):
				families = PATHSIDE; habitat = "pathside"; density = .82
			elif field.pools[i] <= 5 or field.mud[i]:
				families = WET; habitat = "wetland"; density = .84
			elif OUTCROPS.has(field._kinds[i]) and _ledge(center,i,key,area,result):
				continue
			elif near_bedrock(center):
				families = STONY; habitat = "bedrock-edge"; density = .78
			elif field.crowns[i] > .20:
				families = FOREST; habitat = "woodland"; density = .80
			elif tree_count(center) > 0:
				families = EDGE; habitat = "forest-edge"; density = .90
			elif field.coast[i] <= 12:
				families = BACKSHORE; habitat = "backshore"; density = .88
			if habitat in ["meadow","forest-edge","wetland"] and _drift(center, i, key, Vector2i(bx,by), area, result): continue
			if float((key>>11)&255)/255.0 > density: continue
			_group(center,families[(key>>19)%families.size()],Vector2i(bx,by),habitat,area,result)
	# Candidate index and placement key, in the same order on both sides of a seam.
	var sites := field.detail_sites(HALO, SITE_SALT, NEST_PERIOD)
	for j in range(0, sites.size(), 2):
		var index := sites[j]
		var key := sites[j+1]
		@warning_ignore("integer_division")
		var p := field.base + Vector2i(index % IslandGround.GRID, index / IslandGround.GRID)
		var tile = field._tiles[index]
		var has_tree = field._plants[index] == WorldTypes.Tile.TREE
		if tile == WorldTypes.Tile.LAND and field.coast[index] >= 2 and field.coast[index] <= 5:
			_crest(p, index, key, result)
			if field.coast[index] == 3: _bluff(p, key, result)
		if tile == WorldTypes.Tile.SAND and key % 13 == 0:
			_upper_beach(p, key, result)
		if tile == WorldTypes.Tile.LAND and field._kinds[index] in STONE_GROUND:
			_stone_pocket(p, index, key, result)
		if tile == WorldTypes.Tile.MUD and field._kinds[index] == IslandGround.Kind.DAMP_SOIL and field.pools[index] > 1:
			# An exposed patch under the trees is a good foothold for moss
			# or a fern. Leave the bare mud along the water itself open.
			var herb = "moss-patch" if key & 1 else "fern"
			if eligible(p, herb):
				var sprout = _colony(p, herb, p, "damp-soil", key)
				sprout.priority |= SURFACE_ANCHOR
				sprout.scuff = true
				result.append(sprout)
		if has_tree and world.climate_enabled and tile == WorldTypes.Tile.MUD and WorldClimate.tree_species(world,p) == "mangrove":
			_tidal_runner(p, key, result)
		if has_tree and (key & 7) < 3:
			# The crown projects up-screen. Start on the visible half
			# of the trunk so the companions read as one clump.
			var start = (key >> 17) % 5
			var direction: Vector2i = ROOT_DIRECTIONS[start]
			var bend = 1 if start == 0 or (start < 4 and key & 64) else -1
			var next: Vector2i = ROOT_DIRECTIONS[posmod(start + bend,8)]
			var plants = _understory(p,"tree-foot",direction+next)
			# The first slot is directly next to the actual palm trunk.
			if (key & 8) == 0 and plants in [RAINFOREST_GAP,RAINFOREST_SHADE] and WorldClimate.tree_species(world,p) == "palm":
				plants = PALM_FLOOR
			var family: Array
			if not plants.is_empty():
				family = plants[(key >> 12) % plants.size()]
			else:
				# Test the light where the tallest companion takes root. The
				# trunk itself almost always sits inside the crown.
				var fringe = field._index(p + direction + next)
				var sunny = fringe >= 0 and field.crowns[fringe] < 0.65 and (key & 32) != 0
				var choices = SUNLIT_ROOTS if sunny else TREE_FOOT
				family = choices[(key >> 9) % choices.size()]
			var far_side: Vector2i = ROOT_DIRECTIONS[posmod(start + bend * 2,8)]
			var offsets = [direction,direction + next,next,far_side,far_side + next]
			for n in range(family.size()):
				var cell: Vector2i = p + offsets[n]
				var plant = _plant_at(cell,family[n],plants)
				if plant.is_empty() or field._trail(cell) > 0.45: continue
				result.append(_colony(cell,plant,p,"tree-foot",key))
		if tile == WorldTypes.Tile.WATER:
			if key % 17 == 0 and field._water_bodies[index] == WorldTypes.WaterBody.POND:
				_pond_patch(p, key, result)
			if field._banks[index] != 0:
				if key % 37 == 0: _shelf_patch(p, key, result)
				if key % 7 == 0 and field._water_bodies[index] == WorldTypes.WaterBody.POND and eligible(p,"marsh-rush"):
					result.append(_proposal(p,"marsh-rush",p,"water-margin"))
		elif tile == WorldTypes.Tile.MUD and world.climate_enabled and key%3 == 0 and eligible(p,"mangrove-seedling"):
			result.append(_proposal(p,"mangrove-seedling",p,"tidal-mud"))
			if key & 32:
				_tidal_runner(p, key, result)
		elif key%29 == 0 and field.pools[index] >= 1 and field.pools[index] <= 3:
			_pond_bank(p, key, result)
	return result

func _high_ground(cell: Vector2i) -> bool:
	var i = field._index(cell)
	if i < 0 or field._tiles[i] != WorldTypes.Tile.LAND or field.coast[i] < 2: return false
	if field.coast[i] > 2: return true
	# The field counts cardinal steps. A diagonal wave can still reach a
	# scattered root in the second row on a rounded point.
	const W = IslandGround.GRID
	return field.coast[i - W - 1] > 0 and field.coast[i - W + 1] > 0 \
		and field.coast[i + W - 1] > 0 and field.coast[i + W + 1] > 0

func _coastal_growth(p: Vector2i, zone: int, key: int) -> Array:
	if zone == WorldClimate.Region.EQUATORIAL or (zone == WorldClimate.Region.SUBTROPICAL and kind_allowed(world, p, "hibiscus")):
		if (key & 1) == 0: return ["hibiscus", "beach-vine", "dune-grass"]
		return CREST_GROWTH[WorldClimate.Region.EQUATORIAL]
	return CREST_GROWTH[zone]

func _bluff(p: Vector2i, key: int, result: Array[Dictionary]) -> void:
	# Short runs of wind-pruned plants above the wrack. Spread the smaller
	# companions along the contour and tuck the largest one inland.
	if near_path(p) or near_ruins(p) or field.tree_count(p, 1) > 0: return
	var zone = _region_here(p)
	# The temperate shore already supports dense meadow groups.
	if zone == WorldClimate.Region.TEMPERATE and key & 3: return
	# Compare along a single contour. Adjacent blocks never stamp duplicate
	# tufts, even when the coast crosses their common edge at an angle.
	const W = IslandGround.GRID
	var anchor = field._index(p)
	for y in range(-4, 5):
		for x in range(-4, 5):
			if x*x + y*y > 16: continue
			var j = anchor + y * W + x
			if field.coast[j] != 3 or field._tiles[j] != WorldTypes.Tile.LAND: continue
			if WorldTypes.coordinate_hash(p.x+x, p.y+y, world.world_seed + SITE_SALT) > key: return
	var growth = _coastal_growth(p, zone, key)
	var turn = _fringe_turn(p, "upper-beach", key & 3)
	var inland: Vector2i = [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT][turn]
	var along = Vector2i(inland.y, -inland.x) * (1 if key & 64 else -1)
	var cells = [p, p + along, p - along + inland, p + inland + along * 2]
	var plants = [growth[2], growth[1], growth[0] if key & 128 else "pebbles", growth[2]]
	if key & 256: plants = [growth[0], growth[2], "loose-stone" if key & 128 else growth[1], growth[1]]
	for slot in range(2 + (key >> 16) % 3):
		var cell: Vector2i = cells[slot]
		if not _high_ground(cell) or not eligible(cell, plants[slot]): continue
		if field._trail(cell) > .08 or field.tree_count(cell, 2 if slot == 2 else 1) > 0: continue
		result.append(_colony(cell, plants[slot], p, "sea-bluff", key))

# The ridgeline of a small skerry can lie entirely inside the wrack
# band. A local high point in the distance field gives it a sheltered
# patch. On a long straight bank the distance keeps rising inland.
func _crest(p: Vector2i, index: int, key: int, result: Array[Dictionary]) -> void:
	const W = IslandGround.GRID
	var height = field.coast[index]
	if field.coast[index - 1] > height or field.coast[index + 1] > height \
			or field.coast[index - W] > height or field.coast[index + W] > height: return
	if near_path(p) or near_ruins(p) or field.tree_count(p, 3) > 0: return
	for y in range(-4, 5):
		for x in range(-4, 5):
			var other = field.coast[index + y * W + x]
			if other > height: return
			if other == height and WorldTypes.coordinate_hash(p.x+x, p.y+y, world.world_seed + SITE_SALT) > key: return
	var zone = _region_here(p)
	var growth = _coastal_growth(p, zone, key)
	var exposed = height < 3 or key & 8
	var stone = "lichen-rock" if key & 16 else "boulder"
	var axis: Vector2i = ROOT_DIRECTIONS[(key >> 12) & 7]
	var side = Vector2i(-axis.y, axis.x)
	var steps = [Vector2i.ZERO, axis, -axis, side + axis, -side * 2, axis * 2]
	var plants = [stone, growth[1], "loose-stone", growth[2], "pebbles", growth[0]] if exposed \
		else [growth[0], stone, growth[1], "pebbles", growth[2], "loose-stone"]
	for i in steps.size():
		var cell = p + steps[i]
		if not _high_ground(cell) or not eligible(cell, plants[i]) or field._trail(cell) > .08: continue
		var item = _colony(cell, plants[i], p, "headland", key)
		if i == 0: item.priority |= SURFACE_ANCHOR
		result.append(item)

# Keep the taller stem and its low neighbour in the same pocket. The
# second root can trail along the bank or one step up the slope.
func _pond_bank(p: Vector2i, key: int, result: Array[Dictionary]) -> void:
	var plants = _understory(p, "wetland")
	if plants.is_empty(): plants = POND_FRINGE
	elif plants == SEDGE_BANK and (key & 32) == 0:
		if _region_here(p) == WorldClimate.Region.COLD: plants = TAIGA_WET
		else: plants = WILLOW_MARGIN if _willow_margin(p) else TUNDRA_WET
	var family: Array = plants[(key >> 14) % plants.size()]
	if eligible(p, "puddle"): family = ["puddle", family[0]]
	var side: Vector2i = TUFT_GROUPS[(key >> 9) % TUFT_GROUPS.size()][1]
	if key & 64: side.x = -side.x
	for turn in _fringe_turn(p, "wetland", key & 3): side = Vector2i(-side.y,side.x)
	for n in 2:
		var cell: Vector2i = p if n == 0 else p + side
		var plant = _plant_at(cell, family[n], plants)
		if plant.is_empty() or field.pools[field._index(cell)] > 4 or field._trail(cell) > .30: return
		result.append(_colony(cell,plant,p,"pond-bank",key))

# A patch grows from one rhizome. Compare only the sparse candidate
# roots, then let up to three leaves spread in a small fan.
func _pond_patch(p: Vector2i, key: int, result: Array[Dictionary]) -> void:
	if not eligible(p,"lily-pad"): return
	# Dry bank and deep water cannot host a competing patch.
	for y in range(-3,4):
		for x in range(-3,4):
			var rival = WorldTypes.coordinate_hash(p.x+x,p.y+y,world.world_seed + SITE_SALT)
			if rival % 17 == 0 and rival > key and eligible(p + Vector2i(x,y),"lily-pad"): return
	result.append(_colony(p,"lily-pad",p,"pond",key))
	var first = (key >> 9) & 7
	if (key & 7) == 0: return
	var remaining = 1 + int((key & 128) != 0)
	for i in 4:
		var cell: Vector2i = p + ROOT_DIRECTIONS[(first + 2 * i) & 7]
		if not eligible(cell,"lily-pad"): continue
		result.append(_colony(cell,"lily-pad",p,"pond",key))
		remaining -= 1
		if remaining == 0: break

func _shelf_patch(p: Vector2i, key: int, result: Array[Dictionary]) -> void:
	# A stone or reed can break the surface over bare sand. Only the
	# deeper planting needs a change of slope or a rich patch of sediment.
	var kind = ""
	if body(p) == WorldTypes.WaterBody.OCEAN:
		if eligible(p,"tide-stone"): kind = "tide-stone"
		elif eligible(p,"marsh-rush"): kind = "marsh-rush"
	if kind.is_empty():
		kind = SUBMERGED[(key >> 9) % SUBMERGED.size()]
		if not eligible(p, kind): return
		var richness = IslandGround.noise_at(p, 52117, 13, world.world_seed)
		if body(p) == WorldTypes.WaterBody.POND:
			if richness > .30: result.append(_proposal(p, kind, p, "seabed"))
			return
		var height = world.elevation_at(p)
		var relief = 0.0
		for d in IslandGround.OFFSETS:
			relief = maxf(relief, absf(height - world.elevation_at(p + d)))
		if richness + minf(relief * .65, .58) < .24: return
	result.append(_proposal(p, kind, p, "seabed"))
	if key & 32: return
	# Set low offshoots around the anchor. Unlike the main shoot these
	# give way to any established planting from an adjacent colony.
	var start = (key >> 14) & 7
	var remaining = 1 + int(kind in SUBMERGED and (key & 64) != 0)
	var companion = "seagrass" if kind == "rooted-seaweed" else "rooted-seaweed"
	for step in 4:
		var cell: Vector2i = p + ROOT_DIRECTIONS[(start + 3 * step) % 8]
		if body(cell) != WorldTypes.WaterBody.OCEAN: continue
		var shoot = companion
		if (step == 0 and kind not in SUBMERGED) or not eligible(cell, companion):
			shoot = kind
			if not eligible(cell, kind): continue
		var plant = _colony(cell, shoot, p, "seabed", key)
		plant.priority = -1 - (key & 0xffff)
		result.append(plant)
		remaining -= 1
		if remaining == 0: break
		companion = "submerged-rock" if shoot != "submerged-rock" else "rooted-seaweed"

func _upper_beach(p: Vector2i, key: int, result: Array[Dictionary]) -> void:
	if not eligible(p, "dune-grass"): return
	# Colonise the upper edge where the sand meets established vegetation.
	# Clusters on the open beach look like a line following the water height.
	var edge = false
	for direction in IslandGround.OFFSETS:
		if field.tile_at(p + direction) == WorldTypes.Tile.LAND:
			edge = true
			break
	if not edge: return
	# Trace a little arc parallel to the local bank. The flowering plants
	# favour the landward side. Established rocks and debris get first pick.
	var turn = _fringe_turn(p, "upper-beach", key & 3)
	var inland: Vector2i = [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT][turn]
	var along = Vector2i(inland.y, -inland.x) * (1 if key & 64 else -1)
	var positions = [p, p + along + (inland if key & 128 else Vector2i.ZERO), p - along + inland]
	var companion = "sea-thrift" if kind_allowed(world,p,"sea-thrift") else "beach-vine"
	for slot in range(2 + ((key >> 12) & 1)):
		var cell: Vector2i = positions[slot]
		var kind = companion if slot == 1 else "dune-grass"
		if slot > 0 and not eligible(cell, kind): continue
		var plant = _colony(cell, kind, p, "upper-beach", key)
		plant.priority = -1 - (key & 0xffff)
		result.append(plant)

func _stone_pocket(p: Vector2i, i: int, key: int, result: Array[Dictionary]) -> void:
	# Anchor once on the upper-left cell of a little exposed patch. Broad
	# rock shelves already have their own planting groups.
	const ROW = IslandGround.GRID
	var kinds = field._kinds
	if kinds[i - 1] in STONE_GROUND or kinds[i - ROW] in STONE_GROUND: return
	if kinds[i + 1] in STONE_GROUND and kinds[i + ROW] in STONE_GROUND: return
	if field.coast[i] < 3 or field._trail_coverage[i] > 0.45: return
	var chip: String = STONE_CHIPS[(key >> 9) % STONE_CHIPS.size()]
	if not eligible(p, chip): return
	var stone = _colony(p, chip, p, "stone-pocket", key)
	# An isolated mineral patch needs its chip more than the surrounding
	# grass needs another stem. Larger outcrops keep their own planting.
	var right = kinds[i + 1] in STONE_GROUND
	var below = kinds[i + ROW] in STONE_GROUND
	if not right and not below:
		stone.priority |= SURFACE_ANCHOR
		stone.scuff = true
	elif _stone_pair(p, i, right, key, result):
		stone.priority |= SURFACE_ANCHOR
		result.append(stone)
		return
	else:
		stone.priority = -1 - (key & 0xffff)
	result.append(stone)
	if key & 1: return
	var edge = p + Vector2i(-1 if key & 8 else 1, int((key >> 4) & 1))
	if field.kind_at(edge) in STONE_GROUND or field._trail(edge) > 0.45: return
	var tuft = "moss-patch" if tree_count(edge) > 0 else "short-grass"
	if not eligible(edge, tuft): return
	var sprig = _colony(edge, tuft, p, "stone-pocket", key)
	sprig.priority = -1 - (key & 0xffff)
	result.append(sprig)

# A two-cell outcrop gets one larger stone next to its chips. A third
# connected mineral cell belongs to a shelf with its own planting.
func _stone_pair(p: Vector2i, i: int, right: bool, key: int, result: Array[Dictionary]) -> bool:
	var along = 1 if right else IslandGround.GRID
	var cross = IslandGround.GRID if right else 1
	var other = i + along
	for offset in [along, -cross, cross]:
		if field._kinds[other + offset] in STONE_GROUND: return false
	var at = p + (Vector2i.RIGHT if right else Vector2i.DOWN)
	var rock = "lichen-rock" if tree_count(at) else "stones"
	if field._trail_coverage[other] > 0.45 or not eligible(at, rock): return false
	var companion = _colony(at, rock, p, "stone-pocket", key)
	companion.priority |= SURFACE_ANCHOR
	result.append(companion)
	return true

func _tidal_runner(anchor: Vector2i, key: int, result: Array[Dictionary]) -> void:
	# A low runner follows adjacent patches of saline mud. Looking along the
	# four cardinal directions keeps it on the same bank even at a narrow inlet.
	var start = (key >> 9) % 4
	for turn in range(4):
		var direction: Vector2i = ROOT_DIRECTIONS[((start + turn) % 4) * 2]
		var cell = anchor + direction
		if not eligible(cell, "sea-purslane"): continue
		var length = 2 if key & 256 else 1
		for step in range(length):
			if step > 0 and not eligible(cell, "sea-purslane"): break
			var cutting = _colony(cell, "sea-purslane", anchor, "tidal-mud", key)
			# Reserve spare ground, giving every established plant priority.
			cutting.priority = -1 - (key & 0xffff)
			result.append(cutting)
			cell += direction
		break

func _colony(p: Vector2i, kind: String, group: Vector2i, habitat: String, seed_key: int) -> Dictionary:
	var item = _proposal(p,kind,group,habitat)
	# Neighbouring motifs compete as whole plantings. Independent per-stem
	# priorities thin a drift into regularly spaced, isolated singletons.
	item.priority = (seed_key & 0x3fffff00) | (item.priority & 255)
	item.groundcover = true
	return item

func _proposal(p: Vector2i, kind: String, group: Vector2i, habitat: String) -> Dictionary:
	var water_depth = 0.0
	if kind in SUBMERGED or kind in ["lily-pad", "marsh-rush", "tide-stone"]:
		water_depth = -depth(p) if body(p) == WorldTypes.WaterBody.POND else depth(p)
	return {"cell":p,"kind":kind,"preset":"detail:"+kind,"group":group,"habitat":habitat,
		"water_depth":water_depth,"static":true,
		"priority":WorldTypes.coordinate_hash(p.x,p.y,world.world_seed+79139)&0x3fffffff}
