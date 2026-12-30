extends RefCounted

# Optional visual data on generated cells. First plane is the construction
# material, second is a single prop or a clear work yard. Neither adds a tile,
# blocks a route, or needs a node. Indices are stable on the chunk wire.
const CELLS = WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE
enum Finish { NONE, LIMESTONE, TIMBER, TERRACOTTA, SLATE, DRIFTWOOD, FIELDSTONE }
const FIRST_REGIONAL = Finish.FIELDSTONE + 1
const EMPTY = 0
const YARD = 1
# Centre and half size of the luminous panes or coals in native texels.
# The lane renderer and the prop material recognise the same fixtures.
const LIGHT_WELLS = {
	"votive-lamp": Vector4(19, 21, 5, 3),
	"stone-lantern": Vector4(12, 15, 4, 3),
	"bread-oven": Vector4(16, 20, 6, 3),
	"forge": Vector4(19, 31, 6, 4),
}

# First sheltered row in each outdoor painting, measured from its top.
# Keep snow above the timber beams and the goods under an awning dry.
const EAVES = {
	"well": 14, "stall": 25, "thatch": 26, "storm-bell": 12, "wood-shed": 21,
	"baker-stall": 22, "cloth-stall": 12, "fruit-stall": 12, "cloth-awning": 25, "torn-canopy": 31, "palm-stall": 28, "potter-stall": 24,
}

# Raised surfaces leave their feet in shadow even without a canopy.
const RAISED = [
	"bench", "seat", "sawhorse", "trestle", "cart", "anvil", "table", "shelf", "stool", "casks",
	"hand-pump", "barrow", "cider-press", "copper-still", "saw-frame", "plane-bench", "baking-table",
	"stone-lantern", "post-bell", "bread-oven", "stove", "forge", "kiln", "herbarium",
	"ore-cart", "apple-tree", "pear-tree", "sluice", "market-scales", "wrecked-beacon", "old-growth",
	"grape-vine", "sun-gate", "torn-canopy", "hoist",
]

const FIXTURES = [
	"", "yard", "barrel", "jugs", "crate", "sheaf", "woodpile", "fire-ring",
	"column", "rubble", "basket", "coil", "anchor", "net", "wheel", "sign", "sack", "stool",
	"well", "kiln", "sawhorse", "bench", "boat", "stall", "cart", "arch", "thatch",
	"beams", "anvil", "millstone", "bed", "stove", "table", "shelf", "debris", "stele", "flag", "seat",
	"daisies", "sage", "cabbages", "taro", "citrus", "radishes", "pumpkin", "ladder",
	"chopping-block", "laundry", "sails", "ivy-post",
	"beacon", "wreck", "tower", "crane",
	"sea-arch", "stacks", "shelf-rock", "spire", "basalt", "cargo", "keel", "drift-root", "jetty",
	"skiff", "forge", "posts", "signal", "pump", "produce", "urns", "supper", "bookcase",
	"cot", "loom", "sloop", "winch", "casks", "apples",
	"hatchet", "cut-logs", "trestle", "steps", "tool-pot", "washtub", "herb-pot",
	"hand-pump", "ewer", "parcel", "guidepost", "pail", "stone-lantern",
	"kitchen-herbs", "marigolds", "planks", "copper-still", "barrow", "votive-lamp",
	"baker-stall", "cloth-stall", "fruit-stall", "palm-stall", "potter-stall", "mango-basket", "linens",
	"cider-press", "dye-rail", "wood-shed", "saw-frame", "weather-vane", "bread-oven", "baking-table",
	"indigo-vat", "madder-vat", "storm-bell", "post-bell", "broken-axle", "fallen-signal", "chart-board",
	"madder-rail", "spinning-wheel", "plane-bench", "trail-map",
	"rock-shelter", "wellspring", "waystone", "nurse-log", "trail-tent", "survey-tripod",
]

# Preserve the saved indices of retired drawings. Old island chunks can
# still be read and neither the local nor the overview map will draw them.
const RETIRED = ["boat", "sloop", "skiff", "keel", "wreck", "bed", "bookcase", "cot"]

# The block starting at 128 belongs to cutaway fittings. A pair
# starts on the left or at the top. Store a real piece on each floor so a
# chunk never needs the original blueprint, even at a four-way seam.
const INTERIOR = 128
const VERTICAL = 24
enum Part {
	BLUE, BLUE_END, BLUE_REVERSED, BLUE_REVERSED_END,
	RUST, RUST_END, RUST_REVERSED, RUST_REVERSED_END,
	PANTRY, PANTRY_END, BOOKS, BOOKS_END, DINING, DINING_END, BENCH, BENCH_END,
	WORKBENCH, WORKBENCH_END, SAILCLOTH, SAILCLOTH_END,
	PARTITION, PARTITION_END, RUNNER, RUNNER_END,
	BLUE_DOWN, BLUE_DOWN_END, BLUE_UP, BLUE_UP_END,
	RUST_DOWN, RUST_DOWN_END, RUST_UP, RUST_UP_END,
	PANTRY_SIDE, PANTRY_SIDE_END, BOOKS_SIDE, BOOKS_SIDE_END,
	DINING_SIDE, DINING_SIDE_END, BENCH_SIDE, BENCH_SIDE_END,
	WORKBENCH_SIDE, WORKBENCH_SIDE_END, SAILCLOTH_SIDE, SAILCLOTH_SIDE_END,
	PARTITION_SIDE, PARTITION_SIDE_END, RUNNER_SIDE, RUNNER_SIDE_END,
	STOVE, STOOL, CHEST, LAMP, WRITING, CROCKS, SACK, BOX,
	CHAIR, KEG, WOOD, BOWLS,
	ANVIL, FORGE, WHEAT, GRINDSTONE, TACKLE, WHEEL, SLATE, RUINED,
	DOOR, SIDE_DOOR, JAMB, SIDE_JAMB, COLD_STOVE,
	HALL, WORKSHOP, REMAINS, THRESHOLD, HALL_LEFT, HALL_RIGHT,
}

# The original exterior and interior ranges are both part of saved chunks.
# More outdoor drawings occupy the unused tail of the same byte. A landmark
# has no floor, collision tile, room light or simulation layer.
# A window belongs to its wall tile, never to a freestanding prop.
const CASEMENT = 207
const LANDMARK = 208
const LANDMARKS = [
	"travertine", "mudpot", "salt-crust", "hoodoo", "scree",
	"pillow-lava", "erratic", "ice-lens", "fossil",
	"tree-fern", "buttress", "bromeliad", "yucca", "prickly-pear",
	"aloe-bloom", "bracket-stump", "thorn-rose", "cloudberry-mound",
	"adit", "ore-cart", "copper-lode", "apple-tree", "pear-tree",
	"sluice", "sun-shrine", "windthrow", "market-scales",
	"quarry-face", "hot-spring", "basalt-spires", "old-growth", "broken-snag",
	"wrecked-beacon", "guardian", "cloth-awning", "fruit-crate",
	"ore-chute", "mill-wheel", "grape-vine", "fallen-mill", "sulphur",
	"sun-gate", "hollow-root", "torn-canopy", "hoist", "rice", "barley",
]

static func indoor(id: int) -> bool:
	return id >= INTERIOR and id < INTERIOR + Part.size()

static func exterior(id: int) -> String:
	if id >= LANDMARK and id < LANDMARK + LANDMARKS.size(): return LANDMARKS[id - LANDMARK]
	return FIXTURES[id] if id > YARD and id < FIXTURES.size() else ""

static func exterior_id(kind: String) -> int:
	var id := LANDMARKS.find(kind)
	return LANDMARK + id if id >= 0 else FIXTURES.find(kind)

static func visible(id: int) -> bool:
	if indoor(id): return true
	var kind := exterior(id)
	return not kind.is_empty() and not kind in RETIRED

# One outlet per fixture. Sound and the broken ripples use the same
# neighboring cell, including when the far bank is in the next chunk.
const FLOW_STEPS = [Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN]

static func water_outlet(world: WorldData, cell: Vector2i) -> int:
	if world.get_cell(cell.x, cell.y, WorldTypes.Layer.WALL) >= 0: return -1
	for i in FLOW_STEPS.size():
		var p: Vector2i = cell + FLOW_STEPS[i]
		# WorldData returns ocean at missing chunks. There is no visible
		# channel there until the stream supplies an actual water cell.
		if not world.chunks.has(WorldData.chunk_at(p)): continue
		if world.get_cell(p.x, p.y, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.WATER:
			return i
	return -1

static func other_half(id: int) -> Vector2i:
	var part = id - INTERIOR
	if part < 0 or part >= Part.STOVE: return Vector2i.ZERO
	var direction = Vector2i.RIGHT if part < VERTICAL else Vector2i.DOWN
	return -direction if part & 1 else direction

static func valid(field: Variant) -> bool:
	if not field is PackedByteArray or field.size() != CELLS * 2: return false
	for i in range(CELLS):
		var fixture = field[i + CELLS]
		if field[i] >= FIRST_REGIONAL + BuiltinContent.REGIONAL_MUSIC.size(): return false
		if fixture < FIXTURES.size(): continue
		if fixture == CASEMENT and field[i] != 0: continue
		if indoor(fixture):
			if field[i] < (FIRST_REGIONAL if fixture >= INTERIOR + Part.HALL else 1): return false
			continue
		if fixture < LANDMARK or fixture >= LANDMARK + LANDMARKS.size() or field[i] != 0: return false
	return true
