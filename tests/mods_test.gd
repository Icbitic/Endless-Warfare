extends SceneTree

var failures: int = 0
var command_results: Array = []
var directory = "user://mods-test-" + str(OS.get_process_id())

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("MODS: " + message)

func build() -> Dictionary:
	return ModLoader.new().build([directory], "0.3.0")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	ModFixture.install(directory)
	var result = build()
	check(result.error == OK, "folder content and code mods load: " + result.get("message", ""))
	if result.error != OK:
		ModFixture.remove_tree(directory)
		quit(1)
		return
	var configuration: ModConfiguration = result.configuration
	var registry = configuration.content
	check(registry.count() == TileCatalog.DEFINITIONS.size() + 4 and registry.resolve("core:land") == 0 and registry.resolve("core:bush") == 13, "core IDs preserved; new definitions registered")
	check(build().configuration.content.fingerprint() == registry.fingerprint(), "mod profile is deterministic")
	var readme_path = directory.path_join("beacon/README.md")
	var readme = FileAccess.open(readme_path, FileAccess.WRITE)
	readme.store_string("Documentation only.\n")
	readme.close()
	check(build().configuration.content.fingerprint() == registry.fingerprint(), "README changes do not invalidate mod profile")
	DirAccess.remove_absolute(readme_path)
	var config_path = directory.path_join("beacon/config.txt")
	var config_file = FileAccess.open(config_path, FileAccess.WRITE)
	config_file.store_string("Gameplay configuration.\n")
	config_file.close()
	check(build().configuration.content.fingerprint() != registry.fingerprint(), "non-README payload files are included in compatibility hash")
	DirAccess.remove_absolute(config_path)
	check(registry.register_tile("orchard", {}) == ERR_LOCKED, "active registry frozen")
	var visuals = TileVisuals.new(registry)
	check(visuals.valid and visuals.texture_size.y > 48, "custom textures compiled into the shared atlas")
	check(visuals.animation_region(visuals.plant_regions[registry.resolve("beacon:lamp")]).kind == EnvironmentAnimationAtlas.Kind.STILL, "custom mod artwork retains its static pixels")
	check(visuals.animation_region(visuals.plant_regions[WorldTypes.Tile.TREE]).kind == EnvironmentAnimationAtlas.Kind.FOLIAGE, "built-in living foliage retains animation with a custom atlas")
	var wetland = ContentRegistry.new()
	check(wetland.register_tile("wetland", {"id": "wetland:soil", "layer": 0, "visual": {"base": "core:mud"}}) == OK, "content mods can reuse natural mud art on the terrain layer")
	check(wetland.register_tile("wetland", {"id": "wetland:deck", "layer": 1, "visual": {"base": "core:bridge"}, "walkable": true, "spans_water": true}) == OK, "content mods can define a bridge using existing bridge art")
	check(wetland.register_tile("wetland", {"id": "wetland:channel", "layer": 0, "visual": {"base": "core:water"}, "walkable": false, "supports_objects": false, "supports_bridges": true}) == OK and wetland.freeze([], {}) == OK, "custom water can support bridges without supporting ordinary objects")
	var wetland_visuals = TileVisuals.new(wetland)
	var wetland_tile = wetland.resolve("wetland:soil")
	check(wetland_visuals.valid and wetland_visuals.uses_terrain_corners(wetland_tile) and wetland_visuals.terrain_is_mud(wetland_tile), "mod mud uses the same grass and water transitions")
	var mod_bridge = WorldData.new(16, 1, wetland)
	mod_bridge.set_cell(2, 2, 0, wetland.resolve("wetland:channel"))
	check(WorldCommands.place_tile(mod_bridge, Vector2i(2, 2), wetland.resolve("wetland:deck")) == OK and mod_bridge.is_walkable(Vector2i(2, 2)) and wetland_visuals.is_bridge(wetland.resolve("wetland:deck")), "mod bridge art and rules enter rendering and navigation through the registry")
	var orchard = ContentRegistry.new()
	check(orchard.register_tile("orchard", {"id": "orchard:bed", "layer": 2, "visual": {"base": "core:tilled_soil"}}) == OK and orchard.register_tile("orchard", {"id": "orchard:crop", "layer": 5, "visual": {"base": "core:young_crops"}}) == OK and orchard.freeze([], {}) == OK, "mods can reuse separate connected farm soil and crop art")
	var orchard_visuals = TileVisuals.new(orchard)
	var bed = orchard.resolve("orchard:bed")
	var crop = orchard.resolve("orchard:crop")
	check(orchard_visuals.valid and orchard_visuals.is_farm_row(bed) and orchard_visuals.is_farm_row(crop) and orchard_visuals.tiles_connect(bed, WorldTypes.Tile.TILLED_SOIL), "custom farm rows retain authored caps and connect to core beds")
	check(orchard_visuals.animation_region(orchard_visuals.plant_regions[crop]).kind == EnvironmentAnimationAtlas.Kind.CROP, "inherited crop art reuses native wind poses without adding mod simulation")
	var orchard_world = WorldData.new(32, 1, orchard)
	for x in range(3, 8):
		orchard_world.set_cell(x, 3, 0, WorldTypes.Tile.LAND)
		orchard_world.set_cell(x, 3, 2, bed)
		orchard_world.set_cell(x, 3, 5, crop)
	var orchard_job = ChunkMeshJob.new()
	orchard_job.coords = Vector2i.ZERO
	orchard_job.visuals = orchard_visuals
	orchard_job.snapshot = orchard_world.capture_region(Vector2i.ZERO)
	orchard_job.build()
	check(orchard_job.plant_count == 5 and orchard_job.plants[Mesh.ARRAY_VERTEX].size() == 20, "mod crop rows use batched worker meshes without scene nodes")
	var many_sprites = ContentRegistry.new()
	var sprite = Image.create(8, 16, false, Image.FORMAT_RGBA8).save_png_to_buffer()
	for index in range(600):
		many_sprites.add_asset("atlas/sprite_%04d.png" % index, sprite)
	many_sprites.freeze([], {})
	var packed_visuals = TileVisuals.new(many_sprites)
	print("MOD_ATLAS_SIZE: ", packed_visuals.texture_size)
	# Deduplicated five-material corner art adds a bounded shelf to the atlas.
	# Hundreds of mod sprites must still pack well below the 4096-row budget.
	check(packed_visuals.valid and packed_visuals.texture_size.x > 1024 and packed_visuals.texture_size.y < 768, "hundreds of small mod textures pack in two dimensions alongside terrain and wind strips")
	var session = GameSession.new()
	root.add_child(session)
	session.set_physics_process(false)
	var infrastructure_nodes = session.get_child_count()
	check(session.configure_mods(configuration) == OK, "session accepts sealed configuration before world")
	var world = WorldData.new(32, 3, registry)
	world.set_cell(2, 2, 0, registry.resolve("orchard:grassland"))
	session.replace_world(world, 0)
	check(world.is_walkable(Vector2i(2, 2)), "mod terrain participates in navigation")
	check(WorldCommands.place_tile(world, Vector2i(2, 2), registry.resolve("beacon:lamp")) == OK, "objects supported on mod terrain")
	for _i in range(5):
		session.step()
	var key = ModStateStore.thing_key(Vector2i(2, 2), 5)
	check(world.mod_state.get_value("things", key).state.charge == 1, "batched behavior created and ticked")
	check(session.get_child_count() == infrastructure_nodes, "scripted things do not allocate nodes")
	check(session.configure_mods(configuration) == ERR_BUSY, "changing mods with a live world rejected")
	var job = ChunkMeshJob.new()
	job.coords = Vector2i.ZERO
	job.visuals = visuals
	job.snapshot = world.capture_region(Vector2i.ZERO)
	job.build()
	check(job.plant_count == 1 and job.plants[Mesh.ARRAY_TEX_UV].size() == 4, "scripted custom art enters the worker mesh renderer")
	check(session.enqueue_command({"type": "beacon:reset", "payload": {"position": [2, 2]}}, 2, 1) == OK, "custom cooperative command validated")
	session.step()
	check(world.mod_state.get_value("things", key).state.charge == 0, "custom command applied by host")
	check(session.enqueue_command({"type": "beacon:reset", "payload": {"position": [2, 2], "bad": true}}, 2, 2) != OK, "malformed custom payload rejected")
	check(session.enqueue_command({"type": "beacon:reset", "payload": {"position": Vector2i(2, 2)}}, 2, 3) != OK, "engine objects cannot enter the command transport")
	for _i in range(20):
		session.step()
	check(world.mod_state.get_value("systems", "beacon:seconds_active") == 1, "scheduled system state stored under owner namespace")
	var document = SaveService.encode(world, {}, session.tick)
	var restored = SaveService.decode(JSON.parse_string(JSON.stringify(document)), registry)
	check(restored.error == OK and ModData.digest(restored.world.mod_state.snapshot()) == ModData.digest(world.mod_state.snapshot()), "scripted state and custom tiles survive JSON save round trip")
	var save_directory = directory.path_join("saved-world")
	check(SaveService.save_game(save_directory, world, {}, session.tick) == OK, "modded world transaction commits")
	var disk_restored = SaveService.load_game(save_directory, registry)
	check(disk_restored.error == OK and ModData.digest(disk_restored.world.mod_state.snapshot()) == ModData.digest(world.mod_state.snapshot()), "scripted state and custom terrain survive database round trip")
	check(SaveService.load_game(save_directory).error == ERR_DOES_NOT_EXIST, "missing mods cannot fall back to a backup")
	# Additive core art shifts mod handles; all historical tables remap by ID.
	var farm_tiles = [WorldTypes.Tile.TILLED_SOIL, WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]
	for omitted in [[WorldTypes.Tile.MUD, WorldTypes.Tile.BRIDGE] + farm_tiles, [WorldTypes.Tile.BRIDGE] + farm_tiles, farm_tiles]:
		var previous_core = document.duplicate(true)
		previous_core.content_ids = document.content_ids.filter(func(id): return registry.resolve(id) not in omitted)
		for chunk in previous_core.world.chunks:
			for index in range(chunk.terrain.size()):
				chunk.terrain[index] = previous_core.content_ids.find(document.content_ids[chunk.terrain[index]])
			for object in chunk.objects:
				object[3] = previous_core.content_ids.find(document.content_ids[object[3]])
		var previous_restored = SaveService.decode(JSON.parse_string(JSON.stringify(previous_core)), registry)
		check(previous_restored.error == OK and previous_restored.world.snapshot() == world.snapshot(), "pre-mud, pre-bridge and pre-farm tables remap mod terrain and scripted objects correctly")
	check(SaveService.decode(document).error != OK, "missing required mods reject save before replacing world")
	var stripped_profile = document.duplicate(true)
	stripped_profile.mods = []
	check(SaveService.decode(stripped_profile, registry).error == ERR_FILE_CORRUPT, "save cannot omit owners to bypass code-mod compatibility")
	var legacy = {"format": SaveService.FORMAT, "version": 1, "world": WorldData.new(32, 3).snapshot(), "camera": {}, "tick": 0}
	check(SaveService.decode(legacy, registry).error == OK, "version-1 saves can open with a new mod set")
	var tiles_path = directory.path_join("orchard/defs/tiles.json")
	var original_tiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(tiles_path))
	var patched_tiles = original_tiles.duplicate(true)
	patched_tiles.patches = [{"target": "core:bush", "changes": {"name": "Wild shrub", "blocks_movement": true, "visual": {"texture": "art/fern.svg", "region": [0, 0, 8, 16]}}}, {"target": "orchard:fern", "changes": {"name": "Feathery fern"}}]
	ModFixture.write_json(tiles_path, patched_tiles)
	var patched = build()
	check(patched.error == OK and patched.configuration.content.flag(13, "blocks_movement") and patched.configuration.content.name_for(13) == "Wild shrub", "content patches modify core rules and artwork")
	check(patched.error == OK and patched.configuration.content.name_for(patched.configuration.content.resolve("orchard:fern")) == "Feathery fern", "patching a custom visual preserves its qualified asset path")
	check(SaveService.decode(document, patched.configuration.content).error == OK, "compatible content-only update can open existing save")
	patched_tiles.patches = [{"target": "core:bush", "changes": {"layer": 4}}]
	ModFixture.write_json(tiles_path, patched_tiles)
	check(build().error == ERR_UNAUTHORIZED, "patch cannot change a stable definition's layer")
	patched_tiles = original_tiles.duplicate(true)
	patched_tiles.tiles.append(patched_tiles.tiles[0])
	ModFixture.write_json(tiles_path, patched_tiles)
	check(build().error == ERR_ALREADY_EXISTS, "duplicate namespaced definitions rejected")
	ModFixture.write_json(tiles_path, original_tiles)
	# Adding a lexically earlier definition shifts runtime IDs; saves use stable IDs.
	var extra = directory.path_join("aardvark")
	ModFixture.write_json(extra.path_join("info.json"), {"schema_version": 2, "id": "aardvark", "version": "1.0.0", "kind": "content", "game_versions": ["0.3.*"], "definitions": ["tiles.json"]})
	ModFixture.write_json(extra.path_join("tiles.json"), {"schema_version": 1, "tiles": [{"id": "aardvark:floor", "layer": 2, "visual": {"base": "core:clean_floor"}}]})
	var extended = build()
	check(extended.error == OK, "additional content mod loads")
	var remapped = SaveService.decode(document, extended.configuration.content)
	check(remapped.error == OK and remapped.world.get_cell(2, 2, 5) == extended.configuration.content.resolve("beacon:lamp") and registry.resolve("beacon:lamp") != extended.configuration.content.resolve("beacon:lamp"), "saved IDs remap when another mod shifts compact handles")
	var disk_remapped = SaveService.load_game(save_directory, extended.configuration.content)
	check(disk_remapped.error == OK and disk_remapped.world.get_cell(2, 2, 5) == extended.configuration.content.resolve("beacon:lamp"), "binary chunks remap stable IDs after mod handles shift")
	ModFixture.remove_tree(extra)
	session.command_finished.connect(func(_actor, _sequence, error): command_results.append(error))
	check(session.enqueue_command({"type": "beacon:reset", "payload": {"position": [2, 2]}}, 2, 4) == OK, "queue initially valid command")
	world.set_cell(2, 2, 5, -1)
	session.step()
	check(command_results[-1] == ERR_DOES_NOT_EXIST and world.mod_state.get_value("things", key) == null, "execution revalidates changed world and removes orphan state")
	WorldCommands.place_tile(world, Vector2i(2, 2), registry.resolve("beacon:lamp"))
	session.step()
	check(session.enqueue_command({"type": "interact", "position": [2, 2], "layer": 5}, 2, 5) == OK, "generic thing interaction queued")
	session.step()
	check(world.mod_state.get_value("things", key).state.charge == 0, "interaction routed to shared behavior")
	# Content updates may change artwork; code updates require explicit migration.
	var script_path = directory.path_join("beacon/scripts/clock.gd")
	var original_script = FileAccess.get_file_as_string(script_path)
	var file = FileAccess.open(script_path, FileAccess.WRITE)
	file.store_string(original_script + "\n# changed code payload\n")
	file.close()
	var changed = build()
	check(changed.error == OK and SaveService.decode(document, changed.configuration.content).error == ERR_UNAVAILABLE, "changed code hash blocks implicit state migration")
	check(SaveService.load_game(save_directory, changed.configuration.content).error == ERR_UNAVAILABLE, "changed code mod cannot trigger checkpoint or backup rollback")
	file = FileAccess.open(script_path, FileAccess.WRITE)
	file.store_string(original_script)
	file.close()
	var orchard_info = directory.path_join("orchard/info.json")
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(orchard_info))
	manifest.dependencies = [{"id": "absent", "version": "1.*"}]
	ModFixture.write_json(orchard_info, manifest)
	check(build().error == ERR_DOES_NOT_EXIST, "required dependencies resolved before execution")
	manifest.dependencies = [{"id": "beacon", "version": "1.*"}]
	ModFixture.write_json(orchard_info, manifest)
	var beacon_info = directory.path_join("beacon/info.json")
	var beacon_manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(beacon_info))
	beacon_manifest.dependencies = [{"id": "orchard", "version": "1.*"}]
	ModFixture.write_json(beacon_info, beacon_manifest)
	check(build().error == ERR_CYCLIC_LINK, "dependency cycles rejected")
	manifest.dependencies = []
	beacon_manifest.dependencies = []
	ModFixture.write_json(orchard_info, manifest)
	ModFixture.write_json(beacon_info, beacon_manifest)
	file = FileAccess.open(directory.path_join("orchard/hidden_script.gd"), FileAccess.WRITE)
	file.store_string("extends RefCounted\n")
	file.close()
	check(build().error == ERR_UNAUTHORIZED, "undeclared scripts cannot bypass the content-only tier")
	DirAccess.remove_absolute(directory.path_join("orchard/hidden_script.gd"))
	manifest.definitions = ["../tiles.json"]
	check(not ModPackage.valid_manifest(manifest), "path traversal rejected")
	session.queue_free()
	await process_frame
	ModFixture.remove_tree(directory)
	print("MODS_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
