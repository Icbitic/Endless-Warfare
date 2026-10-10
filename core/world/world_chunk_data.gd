class_name WorldChunkData
extends RefCounted

var terrain = PackedInt32Array()
var elevation = PackedFloat32Array() # Disposable sea-level-relative baseline.
var water_bodies = PackedByteArray() # Complete-basin classification, independent of chunk residency.
var objects: Dictionary[Vector3i, int] = {}
var revision: int = 0

func _init():
	terrain.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)
	terrain.fill(WorldTypes.Tile.WATER)
	water_bodies.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)

func get_cell(local: Vector2i, layer: int) -> int:
	if layer == WorldTypes.Layer.TERRAIN:
		return terrain[local.y * WorldTypes.CHUNK_SIZE + local.x]
	return objects.get(Vector3i(local.x, local.y, layer), -1)

func set_cell(local: Vector2i, layer: int, tile: int):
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
	return {"coords": [coords.x, coords.y], "terrain": Array(terrain), "objects": entries}
