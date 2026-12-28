extends RefCounted

# These older sites have shared walls, off-centre doors and open wings.
# The anchor is the first occupied cell in the unrotated plan. Keep each
# group clear of every possible position of the movable room partitions.
const Art = preload("res://core/world/settlement_art.gd")
const P = Art.Part

const REMNANTS = {
	"cabin": [
		Vector3i(1, 2, P.CHEST), Vector3i(1, 3, P.RUINED), Vector3i(8, 2, P.CROCKS),
		Vector3i(9, 2, P.COLD_STOVE), Vector3i(7, 4, P.BENCH),
	],
	"rooms": [
		Vector3i(1, 1, P.WORKBENCH), Vector3i(2, 2, P.STOOL), Vector3i(1, 6, P.BOX),
		Vector3i(9, 1, P.CROCKS), Vector3i(11, 1, P.COLD_STOVE), Vector3i(9, 6, P.PANTRY),
		Vector3i(11, 6, P.RUINED),
	],
	"farmstead": [
		Vector3i(1, 1, P.COLD_STOVE), Vector3i(2, 1, P.WOOD), Vector3i(5, 1, P.CROCKS),
		Vector3i(9, 1, P.PANTRY), Vector3i(8, 4, P.GRINDSTONE), Vector3i(10, 4, P.KEG),
	],
	"l_shaped_lodge": [
		Vector3i(3, 3, P.COLD_STOVE), Vector3i(4, 3, P.WOOD), Vector3i(3, 7, P.CHEST),
		Vector3i(4, 8, P.RUINED), Vector3i(7, 9, P.BOX), Vector3i(12, 3, P.PANTRY),
		Vector3i(13, 4, P.KEG), Vector3i(11, 6, P.CROCKS),
	],
	"twin_sheds": [
		Vector3i(3, 3, P.SAILCLOTH), Vector3i(6, 3, P.TACKLE), Vector3i(7, 3, P.KEG),
		Vector3i(4, 7, P.BOX), Vector3i(6, 7, P.CHEST), Vector3i(12, 4, P.WORKBENCH),
		Vector3i(15, 4, P.BOX), Vector3i(12, 7, P.WHEEL), Vector3i(14, 7, P.WOOD),
	],
	"courtyard_compound": [
		Vector3i(3, 3, P.COLD_STOVE), Vector3i(4, 3, P.WOOD), Vector3i(8, 3, P.PANTRY),
		Vector3i(10, 4, P.KEG), Vector3i(7, 6, P.DINING), Vector3i(7, 7, P.STOOL),
		Vector3i(11, 8, P.BOWLS), Vector3i(14, 3, P.SLATE), Vector3i(15, 3, P.BOOKS),
		Vector3i(20, 5, P.BENCH_SIDE), Vector3i(22, 8, P.RUINED), Vector3i(26, 3, P.BOOKS),
		Vector3i(29, 5, P.WRITING), Vector3i(29, 6, P.CHAIR), Vector3i(33, 3, P.CHEST),
		Vector3i(32, 8, P.RUINED), Vector3i(3, 10, P.KEG), Vector3i(4, 10, P.BOX),
		Vector3i(8, 11, P.STOOL), Vector3i(3, 20, P.PANTRY_SIDE), Vector3i(3, 23, P.CHEST),
		Vector3i(9, 23, P.RUINED), Vector3i(33, 10, P.COLD_STOVE), Vector3i(32, 10, P.WOOD),
		Vector3i(28, 11, P.DINING), Vector3i(27, 20, P.BOX), Vector3i(28, 20, P.WHEEL),
		Vector3i(32, 22, P.WORKBENCH), Vector3i(32, 23, P.STOOL),
	],
	"manor": [
		Vector3i(3, 3, P.BOOKS), Vector3i(7, 3, P.BOOKS), Vector3i(4, 6, P.WRITING),
		Vector3i(4, 7, P.CHAIR), Vector3i(9, 8, P.CHEST), Vector3i(13, 3, P.CROCKS),
		Vector3i(13, 5, P.BENCH_SIDE), Vector3i(17, 5, P.BENCH_SIDE), Vector3i(17, 9, P.SLATE),
		Vector3i(22, 3, P.PANTRY), Vector3i(25, 3, P.COLD_STOVE), Vector3i(25, 4, P.WOOD),
		Vector3i(22, 6, P.DINING), Vector3i(23, 7, P.STOOL), Vector3i(21, 9, P.RUINED),
		Vector3i(3, 11, P.COLD_STOVE), Vector3i(4, 11, P.KEG), Vector3i(8, 11, P.PANTRY),
		Vector3i(8, 14, P.WORKBENCH_SIDE), Vector3i(9, 14, P.STOOL), Vector3i(3, 16, P.CROCKS),
		Vector3i(4, 18, P.BOX), Vector3i(8, 18, P.PANTRY), Vector3i(8, 21, P.KEG),
		Vector3i(3, 21, P.GRINDSTONE), Vector3i(18, 17, P.CHEST),
		Vector3i(21, 17, P.PARTITION_SIDE), Vector3i(25, 17, P.BOOKS), Vector3i(27, 17, P.SLATE),
		Vector3i(24, 21, P.COLD_STOVE), Vector3i(19, 21, P.RUINED),
	],
	"farm_compound": [
		Vector3i(3, 3, P.COLD_STOVE), Vector3i(4, 3, P.WOOD), Vector3i(6, 4, P.DINING),
		Vector3i(6, 5, P.STOOL), Vector3i(3, 8, P.KEG), Vector3i(12, 3, P.PANTRY),
		Vector3i(16, 3, P.CHEST), Vector3i(14, 5, P.BENCH_SIDE), Vector3i(16, 8, P.RUINED),
		Vector3i(3, 11, P.BOX), Vector3i(4, 11, P.SACK), Vector3i(5, 12, P.GRINDSTONE),
		Vector3i(8, 10, P.WORKBENCH), Vector3i(8, 11, P.STOOL), Vector3i(5, 21, P.BOX),
		Vector3i(6, 21, P.CROCKS), Vector3i(12, 21, P.PANTRY_SIDE), Vector3i(5, 23, P.KEG),
		Vector3i(26, 6, P.KEG), Vector3i(27, 6, P.BOX), Vector3i(26, 9, P.GRINDSTONE),
		Vector3i(27, 9, P.WHEAT), Vector3i(26, 13, P.WORKBENCH), Vector3i(27, 14, P.STOOL),
		Vector3i(26, 14, P.SACK), Vector3i(26, 15, P.BOX), Vector3i(27, 16, P.RUINED),
		Vector3i(33, 6, P.PANTRY), Vector3i(37, 6, P.KEG), Vector3i(36, 7, P.SACK),
		Vector3i(37, 7, P.SACK), Vector3i(33, 13, P.WHEEL), Vector3i(34, 15, P.WORKBENCH),
		Vector3i(34, 16, P.STOOL), Vector3i(37, 14, P.WOOD), Vector3i(37, 16, P.CHEST),
	],
	"workshop_yard": [
		Vector3i(3, 3, P.COLD_STOVE), Vector3i(4, 3, P.WOOD), Vector3i(5, 5, P.ANVIL),
		Vector3i(3, 10, P.BOX), Vector3i(4, 11, P.KEG), Vector3i(6, 9, P.BENCH_SIDE),
		Vector3i(15, 3, P.PANTRY), Vector3i(17, 3, P.CHEST), Vector3i(16, 5, P.WRITING),
		Vector3i(16, 6, P.STOOL), Vector3i(20, 8, P.WORKBENCH), Vector3i(20, 9, P.STOOL),
		Vector3i(23, 7, P.WOOD), Vector3i(23, 8, P.WOOD), Vector3i(22, 11, P.WHEEL),
		Vector3i(28, 4, P.BOX), Vector3i(29, 4, P.KEG), Vector3i(31, 4, P.PANTRY),
		Vector3i(32, 6, P.CROCKS), Vector3i(29, 7, P.WORKBENCH_SIDE), Vector3i(30, 7, P.STOOL),
		Vector3i(28, 13, P.SLATE), Vector3i(31, 13, P.BENCH), Vector3i(32, 15, P.RUINED),
		Vector3i(3, 20, P.WHEEL), Vector3i(5, 22, P.PANTRY), Vector3i(8, 23, P.CHEST),
	],
	"chapel": [
		Vector3i(11, 3, P.CROCKS), Vector3i(12, 3, P.SLATE), Vector3i(19, 3, P.SLATE),
		Vector3i(12, 6, P.BENCH), Vector3i(17, 6, P.BENCH), Vector3i(12, 9, P.BENCH),
		Vector3i(17, 9, P.RUINED), Vector3i(12, 12, P.BENCH), Vector3i(17, 12, P.BENCH),
		Vector3i(4, 11, P.BOOKS), Vector3i(5, 12, P.STOOL), Vector3i(4, 16, P.CHEST),
		Vector3i(24, 11, P.CROCKS), Vector3i(26, 11, P.SLATE), Vector3i(25, 16, P.RUINED),
		Vector3i(11, 18, P.SLATE), Vector3i(19, 18, P.CROCKS), Vector3i(11, 20, P.BENCH_SIDE),
		Vector3i(19, 20, P.BENCH_SIDE), Vector3i(18, 23, P.BOX), Vector3i(23, 22, P.COLD_STOVE),
		Vector3i(26, 22, P.PANTRY), Vector3i(26, 25, P.RUINED), Vector3i(23, 25, P.KEG),
	],
	"gatehouse": [
		Vector3i(5, 3, P.BOX), Vector3i(6, 3, P.KEG), Vector3i(8, 5, P.WRITING),
		Vector3i(8, 6, P.STOOL), Vector3i(5, 9, P.BENCH), Vector3i(10, 9, P.RUINED),
		Vector3i(14, 3, P.SLATE), Vector3i(19, 3, P.CROCKS), Vector3i(14, 6, P.BENCH_SIDE),
		Vector3i(19, 6, P.BENCH_SIDE), Vector3i(23, 3, P.PANTRY), Vector3i(27, 3, P.COLD_STOVE),
		Vector3i(26, 3, P.WOOD), Vector3i(25, 6, P.BENCH), Vector3i(23, 9, P.KEG),
		Vector3i(27, 9, P.RUINED), Vector3i(6, 16, P.CHEST), Vector3i(6, 18, P.BENCH),
		Vector3i(10, 18, P.BOX), Vector3i(23, 16, P.COLD_STOVE), Vector3i(23, 17, P.WOOD),
		Vector3i(26, 18, P.WORKBENCH), Vector3i(28, 16, P.KEG),
	],
}

const COURTS = {
	"farmstead": {
		Vector2i(8, 7): "sheaf", Vector2i(12, 6): "barrel",
	},
	"l_shaped_lodge": {
		Vector2i(12, 9): "chopping-block", Vector2i(14, 9): "woodpile",
	},
	"twin_sheds": {
		Vector2i(10, 1): "coil",
	},
	"courtyard_compound": {
		Vector2i(14, 17): "well", Vector2i(16, 19): "pail", Vector2i(14, 21): "washtub",
		Vector2i(21, 16): "ivy-post", Vector2i(23, 20): "tool-pot", Vector2i(20, 22): "rubble",
	},
	"manor": {
		Vector2i(23, 13): "ivy-post", Vector2i(27, 13): "urns", Vector2i(13, 17): "hand-pump",
		Vector2i(13, 21): "washtub",
	},
	"farm_compound": {
		Vector2i(15, 12): "hand-pump", Vector2i(16, 14): "pail", Vector2i(15, 17): "barrow",
		Vector2i(6, 17): "chopping-block", Vector2i(4, 17): "woodpile",
		Vector2i(27, 20): "millstone", Vector2i(29, 21): "sheaf", Vector2i(32, 20): "cart",
		Vector2i(35, 21): "wheel", Vector2i(37, 20): "barrel",
	},
	"workshop_yard": {
		Vector2i(22, 3): "beams", Vector2i(24, 4): "crate", Vector2i(6, 15): "sawhorse",
		Vector2i(8, 16): "cut-logs", Vector2i(4, 16): "hatchet", Vector2i(19, 18): "forge",
		Vector2i(22, 18): "anvil", Vector2i(26, 18): "tool-pot", Vector2i(24, 23): "wheel",
	},
	"chapel": {
		Vector2i(6, 5): "stele", Vector2i(4, 8): "rubble", Vector2i(8, 7): "ivy-post",
		Vector2i(24, 6): "column", Vector2i(26, 7): "debris", Vector2i(5, 21): "stone-lantern",
		Vector2i(8, 24): "stele", Vector2i(5, 25): "stele", Vector2i(22, 5): "urns",
	},
	"gatehouse": {
		Vector2i(14, 10): "ivy-post", Vector2i(19, 10): "column", Vector2i(16, 18): "rubble",
		Vector2i(11, 13): "barrel", Vector2i(4, 13): "wheel", Vector2i(30, 6): "crate",
		Vector2i(30, 8): "planks",
	},
}

static func furnish(plan: Dictionary, large: bool) -> Dictionary:
	var site = plan.duplicate()
	site.finish = Art.Finish.FIELDSTONE if large else Art.Finish.TIMBER
	site.village = false
	site.buildings = []
	site.fixtures = COURTS.get(plan.id, {})
	site.remnants = REMNANTS[plan.id]
	# Keep work areas legible without clearing an abandoned courtyard.
	site.yards = []
	for cell: Vector2i in site.fixtures:
		site.yards.append(Rect2i(cell - Vector2i.ONE, Vector2i(3, 3)))
	return site
