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
	var center = JSON.parse_string(_batch([Vector3i(0,0,-100)])[0].get_string_from_utf8())[0].center
	return Vector2i(center[0],center[1])

func chunks(area: Rect2i) -> Dictionary:
	var first = WorldData.chunk_at(area.position)
	var last = WorldData.chunk_at(area.end - Vector2i.ONE)
	var keys = []
	for y in range(first.y,last.y+1):
		for x in range(first.x,last.x+1):
			keys.append(Vector3i(x,y,-101))
	var raw = _batch(keys)
	var result = {}
	for i in keys.size(): result[Vector2i(keys[i].x,keys[i].y)] = ChunkCodec.unpack(raw[i])
	return result

func fetch(address: Vector3i, speculative: bool = false, survey: bool = false) -> Variant:
	if not _cache.has(address) and not speculative:
		_store(address,_batch([address])[0])
	return super.fetch(address,speculative,survey)

func collect(area: Rect2i, step: int, output: Dictionary, survey: bool = false) -> bool:
	var window = footprint(area,step)
	# A whole atlas can exceed the resident LRU. Keep the view's immutable
	# page references just as the network collector does while downloading.
	var missing = {}
	for y in range(window.position.y,window.end.y):
		for x in range(window.position.x,window.end.x):
			var pos = Vector2i(x,y)
			if output.has(pos): continue
			var address = key(pos,step)
			if _cache.has(address):
				output[pos] = _cache[address]
			else:
				if not missing.has(address): missing[address] = []
				missing[address].append(pos)
	if not missing.is_empty():
		var keys = missing.keys()
		var raw = _batch(keys)
		for i in keys.size():
			_store(keys[i],raw[i])
			for pos in missing[keys[i]]: output[pos] = raw[i]
	return output.size() == window.get_area()
