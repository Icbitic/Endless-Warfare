class_name RegionFixture
extends MapPages

# Development only. Request the same immutable payloads as a live connection
# in batches from the standalone Rust fixture executable.
func _init(world_seed: int):
	seed_value = world_seed

func _batch(keys: Array) -> Array:
	var args = ["batch"]
	for k: Vector3i in keys: args.append_array([str(k.x), str(k.y), str(k.z)])
	var file = IslandFixture.snapshot(seed_value,args)
	var result = []
	for k in keys:
		var size = file.get_32()
		result.append(file.get_buffer(size) if size else PackedByteArray())
	var path = file.get_path_absolute()
	file.close()
	DirAccess.remove_absolute(path)
	return result

func home() -> Vector2i:
	var center = JSON.parse_string(_batch([Vector3i(0,0,-5)])[0].get_string_from_utf8())[0].center
	return Vector2i(center[0],center[1])

func chunks(area: Rect2i) -> Dictionary:
	var first = WorldData.chunk_at(area.position)
	var last = WorldData.chunk_at(area.end - Vector2i.ONE)
	var keys = []
	for y in range(first.y,last.y+1):
		for x in range(first.x,last.x+1):
			keys.append(Vector3i(x,y,-4))
	var raw = _batch(keys)
	var result = {}
	for i in keys.size(): result[Vector2i(keys[i].x,keys[i].y)] = ChunkCodec.unpack(raw[i])
	return result

func fetch(address: Vector3i, speculative: bool = false) -> Variant:
	if not _cache.has(address) and not speculative:
		_store(address,_batch([address])[0])
	return super.fetch(address,speculative)

func collect(area: Rect2i, step: int, output: Dictionary) -> bool:
	var window = footprint(area,step)
	var missing = {}
	for y in range(window.position.y,window.end.y):
		for x in range(window.position.x,window.end.x):
			var address = key(Vector2i(x,y),step)
			if not _cache.has(address): missing[address] = true
	if not missing.is_empty():
		var keys = missing.keys()
		var raw = _batch(keys)
		for i in keys.size(): _store(keys[i],raw[i])
	return super.collect(area,step,output)
