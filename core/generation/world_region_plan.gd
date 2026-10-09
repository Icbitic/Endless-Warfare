class_name WorldRegionPlan
extends RefCounted

# Cheap geographic identity. A planning cell holds at most one region; ocean
# is the background. Storage chunks and simulation domains have separate IDs.
enum Kind { ARCHIPELAGO }
var id: String
var address: Vector2i
var kind: Kind
var seed_value: int
var center: Vector2i
var bounds: Rect2i

func _init(cell: Vector2i, type: Kind, seed_number: int, anchor: Vector2i, reach: int):
	id = "%d:%d" % [cell.x, cell.y]
	address = cell
	kind = type
	seed_value = seed_number
	center = anchor
	bounds = Rect2i(anchor - Vector2i.ONE * reach, Vector2i.ONE * reach * 2)
