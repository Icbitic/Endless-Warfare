class_name SaveCapture
extends RefCounted

# Main-thread boundary: the worker receives independent buffers, never the live
# world, scene tree, mod runtime, or camera. Cache reuse is safe across edits.
var _world: WorldData
var _chunks: Dictionary = {}

func capture(world: WorldData, camera: Dictionary, tick: int, paused: bool) -> Dictionary:
	var started = Time.get_ticks_usec()
	if world != _world:
		_world = world
		_chunks.clear()
	var records: Array = []
	var next_cache: Dictionary = {}
	var copied = 0
	for coords in ([] if world.is_procedural() else world.chunks.keys()):
		var chunk: WorldChunkData = world.chunks[coords]
		var signature = "%d:%d" % [chunk.get_instance_id(), chunk.revision]
		var record: Dictionary = _chunks.get(coords, {})
		if record.get("signature") != signature:
			record = {"coords": coords, "signature": signature, "terrain": chunk.terrain.duplicate(), "objects": chunk.objects.duplicate()}
			copied += 1
		records.append(record)
		next_cache[coords] = record
	_chunks = next_cache
	var metadata = {"format": SaveService.FORMAT, "version": SaveService.VERSION,
		"world": {"size": world.map_size, "seed": world.world_seed, "generation": world.generation_info.duplicate(true)},
		"camera": camera.duplicate(true), "tick": tick, "paused": paused,
		"content_ids": world.content.id_table(), "mods": world.content.profile(), "mod_state": world.mod_state.snapshot()}
	if world.is_procedural():
		metadata.world.edits = world.edit_snapshot()
	if world.is_ocean():
		metadata.world.claims = world.claims.snapshot()
	return {"metadata": metadata, "chunks": records, "world_id": world.get_instance_id(), "registry": world.content,
		"copied_chunks": copied, "capture_usec": Time.get_ticks_usec() - started}

func clear() -> void:
	_world = null
	_chunks.clear()
