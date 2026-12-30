class_name WorldChunkData
extends RefCounted

const Settlement = preload("res://core/world/settlement_art.gd")
var settlement = PackedByteArray()
var terrain = PackedInt32Array()
var elevation = PackedFloat32Array() # Disposable sea-level-relative baseline.
var landform_height = PackedFloat32Array() # Land-only relief; never changes water optics.
var water_bodies = PackedByteArray() # Complete-basin classification, independent of chunk residency.
var objects: Dictionary[Vector3i, int] = {}
var tradition: int = 0 # One-based regional ID, independent of construction edits.
var revision: int = 0

func same_data(other: WorldChunkData) -> bool:
	return other != null and tradition == other.tradition and terrain == other.terrain and elevation == other.elevation and water_bodies == other.water_bodies and settlement == other.settlement and objects == other.objects

func _init():
	terrain.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)
	terrain.fill(WorldTypes.Tile.WATER)
	water_bodies.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)

func get_cell(local: Vector2i, layer: int) -> int:
	if layer == WorldTypes.Layer.TERRAIN:
		return terrain[local.y * WorldTypes.CHUNK_SIZE + local.x]
	return objects.get(Vector3i(local.x, local.y, layer), -1)

func decorate(index: int, finish: int, fixture: int) -> void:
	if settlement.is_empty(): settlement.resize(Settlement.CELLS * 2)
	settlement[index] = finish
	settlement[index + Settlement.CELLS] = fixture

func set_cell(local: Vector2i, layer: int, tile: int):
	# Rebuilding a cell removes the original decoration. An overhead roof
	# edit leaves the furnishings and the room below it intact.
	if not settlement.is_empty() and layer != WorldTypes.Layer.ROOF and get_cell(local, layer) != tile:
		decorate(local.y * WorldTypes.CHUNK_SIZE + local.x, 0, 0)
	if layer == WorldTypes.Layer.TERRAIN:
		terrain[local.y * WorldTypes.CHUNK_SIZE + local.x] = tile
	elif tile == -1:
		objects.erase(Vector3i(local.x, local.y, layer))
	else:
		objects[Vector3i(local.x, local.y, layer)] = tile
	revision += 1

func snapshot(coords: Vector2i) -> Dictionary:
	var entries = []
	var positions = objects.keys()
	positions.sort_custom(func(a: Vector3i, b: Vector3i): return a.z * 1024 + a.y * 32 + a.x < b.z * 1024 + b.y * 32 + b.x)
	for pos in positions:
		entries.append([pos.x, pos.y, pos.z, objects[pos]])
	var data = {"coords": [coords.x, coords.y], "terrain": Array(terrain), "objects": entries}
	if not settlement.is_empty(): data.settlement = Array(settlement)
	return data
