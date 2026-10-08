extends SceneTree

var failures = 0
var session: GameSession
var results: Array = []

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("TERRAIN_STREAM: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	Engine.max_fps = 120
	session = GameSession.new()
	root.add_child(session)
	session.set_physics_process(false)
	session.terrain_stream.prefetch_regions = 0
	session.terrain_stream.max_cached_regions = 2
	session.command_finished.connect(func(_actor, sequence, error): results.append([sequence, error]))
	var started = Time.get_ticks_msec()
	check(await session.new_world(4096, 12345) == OK, "large ocean starts")
	print("TERRAIN_STARTUP_MS: ", Time.get_ticks_msec() - started)
	var world = session.world
	check(world.is_procedural() and world.regions.size() == 1, "startup generates one region, not the entire ocean")
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	var plan = OceanLayoutPlan.create(world.map_size, world.world_seed, profile)
	var start = Vector2i(world.generation_info.start[0], world.generation_info.start[1])
	var initial = ProceduralTerrain.region_at(start)
	check(world.is_walkable(start), "initial region includes a useful land interior")
	var expected = _generate(initial, world, profile)
	check(_region_cells(world, initial) == _generated_cells(expected), "startup and coordinate generation agree")
	check(WorldCommands.place_tile(world, start, WorldTypes.Tile.CLEAN_FLOOR) == OK, "loaded terrain accepts gameplay edits")
	var removed = _remove_generated_plant(world)
	check(removed != Vector2i(-1, -1), "test removes a generated plant")
	var edited = _region_cells(world, initial)
	var snapshot = world.snapshot()
	check(snapshot.chunks.is_empty() and snapshot.edits.size() == 2, "saves contain only the procedural descriptor and sparse edits")
	world.unload_region(initial)
	check(world.chunks.is_empty() and world.get_cell(start.x, start.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "eviction releases actual data and retains the edit journal")
	check(WorldCommands.place_tile(world, start, WorldTypes.Tile.DIRT_ROAD) == ERR_UNAVAILABLE, "unknown baseline cannot be edited as if it were water")
	check(session.pathfinder.find_path(start, start + Vector2i.RIGHT).error == ERR_UNAVAILABLE, "navigation reports unloaded terrain explicitly")
	world.install_region(initial, _generate(initial, world, profile))
	check(_region_cells(world, initial) == edited and world.snapshot() == snapshot, "regeneration restores every baseline cell and gameplay edit")
	_check_saves(world, initial, edited, profile)
	_check_invalid(world)
	# Command pins demand server-side terrain even when the local camera is away.
	var remote: Vector2i = plan.island_groups[-1].center
	if ProceduralTerrain.region_at(remote) == initial:
		remote = plan.island_groups[0].center
	var target = ProceduralTerrain.region_at(remote)
	world.unload_region(target)
	check(session.enqueue_command({"type": "place_tile", "position": [remote.x, remote.y], "tile": WorldTypes.Tile.CLEAN_FLOOR}, 2, 77) == OK, "remote command queues with a terrain pin")
	for _attempt in range(2400):
		session.step()
		if results.has([77, OK]):
			break
		await process_frame
	check(results.has([77, OK]) and world.get_cell(remote.x, remote.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "queued remote command applies after generation")
	# Visit distant regions with a small LRU. The independent journal never grows
	# merely because generated baseline terrain was explored or evicted.
	var edit_count = world.edit_snapshot().size()
	for coords in [Vector2i(0, 0), Vector2i(7, 7), Vector2i(0, 7), initial]:
		session.terrain_stream.request_view(Rect2i(coords * ProceduralTerrain.REGION_SIZE + Vector2i.ONE * 256, Vector2i.ONE))
		await _wait_stream()
		check(world.regions.has(coords), "view demand loads distant regions")
		check(world.regions.size() <= 2, "LRU bounds resident terrain regions")
	check(session.terrain_stream.unloaded_regions > 0, "streamer unloads regions automatically")
	check(world.edit_snapshot().size() == edit_count and world.get_cell(start.x, start.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "exploration does not dirty terrain and edits survive automatic eviction")
	_check_seams(world, profile, plan)
	await _check_epoch(world)
	await _check_mods()
	print("TERRAIN_STREAM_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures); elapsed_ms=", Time.get_ticks_msec() - started)
	quit(0 if failures == 0 else 1)

func _wait_stream() -> void:
	for _attempt in range(2400):
		await process_frame
		if session.terrain_stream.is_idle():
			return
	check(false, "stream settles within its deadline")

func _remove_generated_plant(world: WorldData) -> Vector2i:
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			if local.z == 5:
				var position = coords * 32 + Vector2i(local.x, local.y)
				world.set_cell(position.x, position.y, 5, -1)
				return position
	return Vector2i(-1, -1)

func _generate(coords: Vector2i, world: WorldData, profile: TerrainGenerationProfile) -> Dictionary:
	var result = ProceduralTerrain.generate_region(coords, world.map_size, world.world_seed, profile, world.content)
	check(result.error == OK, "coordinate generation succeeds")
	return result

func _region_cells(world: WorldData, region: Vector2i) -> Array:
	var records = []
	for coords in world.chunks:
		if ProceduralTerrain.region_at(coords * WorldTypes.CHUNK_SIZE) == region:
			records.append(world.chunks[coords].snapshot(coords))
	records.sort_custom(func(a, b): return Vector2i(a.coords[0], a.coords[1]) < Vector2i(b.coords[0], b.coords[1]))
	return records

func _generated_cells(generated: Dictionary) -> Array:
	var temporary = WorldData.new(4096, 1)
	temporary.chunks.assign(generated.chunks)
	return _region_cells(temporary, ProceduralTerrain.region_at(generated.chunks.keys()[0] * 32)) if not generated.chunks.is_empty() else []

func _check_saves(world: WorldData, region: Vector2i, expected: Array, profile: TerrainGenerationProfile) -> void:
	var encoded = SaveService.encode(world)
	var decoded = SaveService.decode(JSON.parse_string(JSON.stringify(encoded)))
	check(decoded.error == OK and decoded.world.chunks.is_empty(), "JSON restores the journal without preloading the ocean")
	if decoded.error == OK:
		decoded.world.install_region(region, _generate(region, decoded.world, profile))
		check(_region_cells(decoded.world, region) == expected, "JSON reload regenerates identical edited terrain")
	var directory = "user://stream-test-" + str(OS.get_process_id())
	check(SaveService.save_game(directory, world, {}, 99) == OK, "transactional storage saves a procedural world")
	var loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.tick == 99 and loaded.world.snapshot() == world.snapshot(), "SQLite round trip preserves descriptor and journal")
	if loaded.error == OK:
		loaded.world.install_region(region, _generate(region, loaded.world, profile))
		check(_region_cells(loaded.world, region) == expected, "SQLite reload restores edited region cells")
	ModFixture.remove_tree(directory)

func _check_invalid(world: WorldData) -> void:
	var original = SaveService.encode(world)
	for edit in [[0, 0, 0, -1], [4096, 1, 0, 0], [1, 1, 5, WorldTypes.Tile.LAND]]:
		var bad = original.duplicate(true)
		bad.world.edits.append(edit)
		check(SaveService.decode(bad).error != OK, "invalid procedural journal rejected")
	var duplicate = original.duplicate(true)
	duplicate.world.edits.append(duplicate.world.edits[0].duplicate())
	check(SaveService.decode(duplicate).error != OK, "duplicate edit address rejected")
	var version = original.duplicate(true)
	version.world.generation.version += 1
	check(SaveService.decode(version).error == ERR_UNAVAILABLE, "incompatible generator never silently changes saved geography")
	var missing = original.duplicate(true)
	missing.world.erase("edits")
	check(SaveService.decode(missing).error != OK, "missing journal rejected")
	var remapped = original.duplicate(true)
	var old = remapped.content_ids[0]
	remapped.content_ids[0] = remapped.content_ids[WorldTypes.Tile.MUD]
	remapped.content_ids[WorldTypes.Tile.MUD] = old
	remapped.world.edits.append([1, 1, 0, 0])
	var decoded = SaveService.decode(remapped)
	check(decoded.error == OK and decoded.world.get_cell(1, 1, 0) == WorldTypes.Tile.MUD, "journal handles remap through stable namespaced IDs")
	var patched = ContentRegistry.new()
	patched.patch_tile("example", "core:land", {"walkable": false})
	patched.freeze([], {})
	check(SaveService.decode(original, patched).error == ERR_UNAVAILABLE, "changed generation rules cannot silently change a saved baseline")
	var cosmetic = ContentRegistry.new()
	cosmetic.patch_tile("example", "core:land", {"name": "Meadow"})
	cosmetic.freeze([], {})
	check(SaveService.decode(original, cosmetic).error == OK, "cosmetic content updates remain compatible")

func _check_seams(world: WorldData, profile: TerrainGenerationProfile, plan: Dictionary) -> void:
	# Compare slices against a whole geographic feature, including all overlay
	# layers. This catches coast, vegetation and ruin seams at a loading border.
	for recipe in plan.island_groups:
		var first = ProceduralTerrain.region_at(recipe.bounds.position)
		var last = ProceduralTerrain.region_at(recipe.bounds.end - Vector2i.ONE)
		if first == last:
			continue
		var source = WorldData.new(recipe.bounds.size.x, recipe.seed, world.content)
		TerrainGenerator.new().generate_island_group(source, recipe, profile)
		var assembled = WorldData.new(world.map_size, world.world_seed, world.content)
		assembled.generation_info = world.generation_info.duplicate(true)
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var coords = Vector2i(x, y)
				assembled.install_region(coords, _generate(coords, world, profile))
		var identical = true
		for y in range(source.map_size):
			for x in range(source.map_size):
				var position = recipe.bounds.position + Vector2i(x, y)
				for layer in range(6):
					identical = identical and source.get_cell(x, y, layer) == assembled.get_cell(position.x, position.y, layer)
		check(identical, "an island crossing storage regions has no terrain or decoration seams")
		return
	check(false, "test seed exercises a geographic feature across loading regions")

func _check_epoch(world: WorldData) -> void:
	session.terrain_stream.request_view(Rect2i(1000, 1000, 1, 1))
	session.terrain_stream._process(0.0)
	var replacement = WorldData.new(32, 8)
	session.replace_world(replacement, 0)
	for _attempt in range(2400):
		await process_frame
		if session.terrain_stream.is_idle():
			break
	check(replacement.chunks.is_empty(), "old worker results cannot enter a replacement world")
	check(world != session.world, "replacement owns its terrain")

func _check_mods() -> void:
	var directory = "user://stream-mod-test-" + str(OS.get_process_id())
	ModFixture.install(directory)
	var configuration = ModLoader.new().build([directory], "0.3.0").configuration
	var mod_session = GameSession.new()
	root.add_child(mod_session)
	mod_session.set_physics_process(false)
	check(mod_session.configure_mods(configuration) == OK, "streaming supports a sealed mod registry")
	var world = WorldData.new(1024, 42, configuration.content)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": TerrainGenerationProfile.new().snapshot(), "start": [10, 10], "streaming": ProceduralTerrain.descriptor(configuration.content)}
	var chunk = WorldChunkData.new()
	chunk.set_cell(Vector2i(10, 10), 0, WorldTypes.Tile.LAND)
	chunk.set_cell(Vector2i(10, 10), 5, configuration.content.resolve("beacon:lamp"))
	world.install_region(Vector2i.ZERO, {"error": OK, "chunks": {Vector2i.ZERO: chunk}, "geography": {}})
	mod_session.replace_world(world, 0)
	var state = world.mod_state.snapshot()
	check(not state.things.is_empty() and world.edit_snapshot().size() == 1, "generated scripted objects retain their definition with saved state")
	world.unload_region(Vector2i.ZERO)
	for _tick in range(10):
		mod_session.step()
	check(world.mod_state.snapshot().things == state.things, "eviction suspends scripted objects without removing their state")
	check(SaveService.decode(SaveService.encode(world), world.content).error == OK, "unloaded scripted objects validate during save/load")
	world.install_region(Vector2i.ZERO, {"error": OK, "chunks": {}, "geography": {}})
	mod_session.mod_runtime.synchronize()
	check(world.mod_state.snapshot().things == state.things, "reload resumes objects without replaying creation")
	mod_session.queue_free()
	await process_frame
	ModFixture.remove_tree(directory)
