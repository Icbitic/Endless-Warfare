extends Node

var root: Window:
	get: return get_tree().root
var process_frame: Signal:
	get: return get_tree().process_frame
var current_scene: Node:
	set(value): get_tree().current_scene = value
func quit(code: int = 0) -> void:
	get_tree().quit(code)

var failures = 0
var base: String

class FailingStore extends SaveDatabase:
	var fail_pruning = false
	var fail_backup = false
	func _query(sql: String, bindings: Array = []) -> bool:
		if fail_pruning and sql.begins_with("DELETE FROM blobs"):
			_failure = SaveService.failure(ERR_FILE_CANT_WRITE, "Injected storage failure before commit")
			return false
		return super._query(sql, bindings)
	func _backup(path: String, registry: ContentRegistry) -> Dictionary:
		if fail_backup:
			return SaveService.failure(ERR_FILE_CANT_WRITE, "Injected backup failure")
		return super._backup(path, registry)

func _ready():
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("PERSISTENCE: " + message)

func fixture() -> WorldData:
	var world = WorldData.new(65, 23)
	world.set_cell(1, 1, 0, WorldTypes.Tile.LAND)
	world.set_cell(33, 33, 0, WorldTypes.Tile.LAND)
	world.set_cell(64, 64, 0, WorldTypes.Tile.LAND)
	world.set_cell(1, 1, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	return world

func sql(directory: String, statement: String, bindings: Array = []) -> Array:
	var db = SQLite.new()
	db.verbosity_level = 0
	db.path = directory.path_join(SaveService.FILE_NAME)
	check(db.open_db(), "test SQL connection")
	check(db.query_with_bindings(statement, bindings), "test SQL operation")
	var result = db.query_result.duplicate(true)
	db.close_db()
	return result

func _run():
	base = "user://persistence-tests-" + str(OS.get_process_id())
	remove_tree(base)
	_test_codec()
	_test_transactions()
	_test_compatibility()
	await _test_worker()
	await _test_game()
	await _test_protected_startup()
	remove_tree(base)
	print("PERSISTENCE_RESULT: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	var arguments = OS.get_cmdline_user_args()
	var report_index = arguments.find("--persistence-report")
	if report_index >= 0 and report_index + 1 < arguments.size():
		var report = FileAccess.open(arguments[report_index + 1], FileAccess.WRITE)
		report.store_string(JSON.stringify({"failures": failures, "debug_build": OS.is_debug_build(), "user_directory": OS.get_user_data_dir()}))
		report.close()
	quit(0 if failures == 0 else 1)

func _test_codec():
	var world = fixture()
	var chunk = world.chunks[Vector2i.ZERO]
	var raw = SaveChunkCodec.encode(chunk.terrain, chunk.objects)
	var decoded = SaveChunkCodec.decode(raw)
	check(decoded.error == OK and decoded.terrain == chunk.terrain and decoded.objects == chunk.objects, "portable chunk codec round trip")
	var blob = SaveChunkCodec.pack(raw)
	check(SaveChunkCodec.unpack(blob.hash, blob.raw_size, blob.payload, SaveChunkCodec.MAX_RAW_BYTES).raw == raw, "compressed checksummed round trip")
	check(SaveChunkCodec.unpack("0".repeat(64), blob.raw_size, blob.payload, SaveChunkCodec.MAX_RAW_BYTES).error == ERR_FILE_CORRUPT, "payload corruption rejected")
	check(SaveChunkCodec.unpack(blob.hash, 2147483647, blob.payload, SaveChunkCodec.MAX_RAW_BYTES).error == ERR_FILE_CORRUPT, "decompression allocation bounded")
	var bad = raw.duplicate()
	bad.encode_u16(4, 999)
	check(SaveChunkCodec.decode(bad).error == ERR_FILE_UNRECOGNIZED, "future chunk codec rejected")
	bad = raw.slice(0, raw.size() - 1)
	check(SaveChunkCodec.decode(bad).error == ERR_FILE_CORRUPT, "truncated chunk rejected")
	var document = SaveService.encode(world)
	document.world.chunks[2].terrain[1] = WorldTypes.Tile.LAND
	check(SaveService.decode(document).error == ERR_FILE_CORRUPT, "partial chunk padding cannot contain terrain outside the map")

func _test_transactions():
	var directory = base.path_join("transactions")
	var world = fixture()
	var capture = SaveCapture.new()
	var store = FailingStore.new()
	var view = {"position": [17.5, 22.0], "zoom": [2.25, 2.25]}
	var first = store.write(directory, capture.capture(world, view, 10, true), {}, 3)
	check(first.error == OK and first.committed and not first.has("warning"), "first transaction and independent backup")
	if first.error != OK:
		return
	var loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.world.snapshot() == world.snapshot() and loaded.tick == 10 and loaded.paused and loaded.camera == view, "all state restored together")
	world.set_cell(1, 2, 0, WorldTypes.Tile.LAND)
	var second = store.write(directory, capture.capture(world, view, 11, false), first.token, 3)
	check(second.error == OK and second.stored_chunks == 1 and second.reused_chunks == 2 and second.copied_chunks == 1 and second.encoded_chunks == 1, "only changed chunks copied, encoded and stored")
	if second.error != OK:
		return
	var third = store.write(directory, capture.capture(world, view, 12, false), second.token, 3)
	check(third.error == OK and third.stored_chunks == 0 and third.copied_chunks == 0 and third.encoded_chunks == 0, "unchanged chunk cache reused")
	check(store.write(directory, capture.capture(world, view, 13, false), first.token).error == ERR_ALREADY_IN_USE, "stale game instance cannot overwrite newer progress")
	check(store.head(directory).token == third.token, "rejected save leaves head unchanged")
	store.fail_pruning = true
	world.set_cell(2, 2, 0, WorldTypes.Tile.LAND)
	check(store.write(directory, capture.capture(world, view, 13, false), third.token).error == ERR_FILE_CANT_WRITE, "failure before commit reported")
	check(store.head(directory).token == third.token and SaveService.load_game(directory).tick == 12, "failed transaction rolls back chunks, head and pruning")
	store.fail_pruning = false
	var backup_hash = FileAccess.get_sha256(directory.path_join(SaveService.FILE_NAME + ".bak"))
	store.fail_backup = true
	var fourth = store.write(directory, capture.capture(world, view, 13, false), third.token, 3)
	check(fourth.error == OK and fourth.committed and fourth.has("warning"), "backup failure does not misreport a committed checkpoint")
	check(FileAccess.get_sha256(directory.path_join(SaveService.FILE_NAME + ".bak")) == backup_hash, "failed backup refresh preserves previous verified backup")
	store.fail_backup = false
	var abandoned = directory.path_join(SaveService.FILE_NAME + ".backup-0123456789abcdef.tmp")
	var interrupted_file = FileAccess.open(abandoned, FileAccess.WRITE)
	interrupted_file.store_string("unfinished backup")
	interrupted_file.close()
	var token = fourth.token
	for tick in range(14, 18):
		var result = store.write(directory, capture.capture(world, view, tick, false), token, 3)
		check(result.error == OK, "bounded history transaction")
		token = result.token
	check(not FileAccess.file_exists(abandoned), "unpublished interrupted backups cleaned only after verified replacement")
	check(sql(directory, "SELECT count(*) AS count FROM checkpoints")[0].count == 3, "checkpoint retention bounded")
	check(sql(directory, "SELECT count(*) AS count FROM blobs WHERE hash NOT IN (SELECT meta_hash FROM checkpoints UNION SELECT hash FROM checkpoint_chunks)")[0].count == 0, "unreferenced blobs collected transactionally")
	sql(directory, "UPDATE blobs SET payload=? WHERE hash=(SELECT meta_hash FROM checkpoints WHERE id=?)", [PackedByteArray([0, 1, 2]), token.checkpoint])
	loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.recovered and loaded.tick == 16, "damaged compressed bytes rejected before decompression and recovered as a whole checkpoint")
	sql(directory, "UPDATE checkpoints SET manifest=? WHERE id=?", ["0".repeat(64), token.checkpoint])
	loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.recovered and loaded.tick == 16 and loaded.token == token, "corrupt latest checkpoint recovers previous whole checkpoint")
	# An incompatible version is never permission to silently roll back progress.
	sql(directory, "PRAGMA user_version=999")
	check(SaveService.load_game(directory).error == ERR_FILE_UNRECOGNIZED, "future disk schema blocks fallback even with a valid backup")
	check(store.write(directory, capture.capture(world, view, 18, false), token).error == ERR_FILE_UNRECOGNIZED, "future database not modified by save")
	sql(directory, "PRAGMA user_version=1")
	var path = directory.path_join(SaveService.FILE_NAME)
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string("corrupt primary")
	file.close()
	var damaged = FileAccess.get_sha256(path)
	loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.recovered and loaded.write_blocked and loaded.tick == 17, "independent backup recovers a physically damaged database")
	check(FileAccess.get_sha256(path) == damaged, "recovery preserves corrupt original for diagnosis")

func _test_compatibility():
	var directory = base.path_join("json-import")
	DirAccess.make_dir_recursive_absolute(directory)
	var world = fixture()
	var legacy = directory.path_join(SaveService.LEGACY_FILE_NAME)
	var file = FileAccess.open(legacy, FileAccess.WRITE)
	file.store_string(JSON.stringify(SaveService.encode(world, {}, 71, true)))
	file.close()
	var hash = FileAccess.get_sha256(legacy)
	var imported = SaveService.load_game(directory)
	check(imported.error == OK and imported.tick == 71 and imported.world.snapshot() == world.snapshot(), "version 2 JSON import")
	check(SaveService.save_game(directory, imported.world, imported.camera, imported.tick, imported.paused) == OK, "legacy import migrates on next successful save")
	check(FileAccess.get_sha256(legacy) == hash and SaveService.load_game(directory).tick == 71, "migration preserves original JSON bytes")
	var backup = legacy + ".bak"
	DirAccess.copy_absolute(legacy, backup)
	DirAccess.remove_absolute(directory.path_join(SaveService.FILE_NAME))
	DirAccess.remove_absolute(directory.path_join(SaveService.FILE_NAME + ".bak"))
	file = FileAccess.open(legacy, FileAccess.WRITE)
	file.store_string("{")
	file.close()
	check(SaveService.load_game(directory).get("recovered", false), "legacy JSON backup recovery")
	file = FileAccess.open(legacy, FileAccess.WRITE)
	file.store_string(JSON.stringify({"format": SaveService.FORMAT, "version": 999}))
	file.close()
	check(SaveService.load_game(directory).error == ERR_FILE_UNRECOGNIZED, "unsupported JSON version cannot fall back silently")

func _test_worker():
	var directory = base.path_join("worker")
	var coordinator = SaveCoordinator.new()
	root.add_child(coordinator)
	var world = fixture()
	var original = world.snapshot()
	check(coordinator.begin_save(directory, world, {}, 37, true) == OK, "background save starts")
	check(coordinator.begin_save(directory, world, {}, 38, true) == ERR_BUSY, "bounded single writer rejects queued duplicate")
	world.set_cell(1, 1, 0, WorldTypes.Tile.WATER)
	await coordinator.wait_idle()
	var loaded = SaveService.load_game(directory)
	check(loaded.error == OK and loaded.world.snapshot() == original and loaded.tick == 37, "worker owns immutable state at captured tick")
	check((await coordinator.save(directory, world, {}, 38, false)).error == OK, "next background checkpoint succeeds")
	check((await coordinator.load_game(directory, world.content)).tick == 38, "background loader returns validated state")
	coordinator.queue_free()
	await process_frame

func _test_game():
	var settings = root.get_node("Settings")
	settings.saven_path = base.path_join("game")
	settings.autosave_interval_seconds = 1
	settings.save_before_quit = true
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	current_scene = game
	var world = fixture()
	game.session.replace_world(world, 41)
	game.session.set_physics_process(false)
	game.camera.set_process(false)
	game._process(1.1)
	await game.persistence.wait_idle()
	check(SaveService.load_game(settings.saven_path).tick == 41, "periodic autosave uses authority checkpoint")
	var local_hash = FileAccess.get_sha256(settings.saven_path.path_join(SaveService.FILE_NAME))
	game.session.replace_world(WorldData.new(65, 99, game.session.content), 42, true)
	game._process(5.0)
	await process_frame
	check(not game.persistence.is_busy() and FileAccess.get_sha256(settings.saven_path.path_join(SaveService.FILE_NAME)) == local_hash, "retained remote world excluded from periodic autosave")
	game.session.replace_world(world, 43)
	# A stale token forces the actual quit path to fail without terminating.
	var external_token = SaveService.load_game(settings.saven_path).token
	check(SaveService.save_game(settings.saven_path, world, {}, 44, false, external_token) == OK, "external writer fixture")
	game.request_close()
	while game.persistence.is_busy():
		await process_frame
	await process_frame
	check(game._closing and game._close_dialog != null and game._close_dialog.visible and game.session.world == world, "failed final save keeps current world alive with an explicit decision")
	game._close_dialog.hide()
	game._resume_after_failed_close()
	check(not game._closing and not game._busy, "failed close can resume safely")
	check(await game.save_as(base.path_join("game-copy")) == OK, "save-as escapes a stale/recovered destination without overwriting it")
	check(SaveService.load_game(settings.saven_path).tick == 43, "save-as captures current world")
	var observed_pause = []
	game.session.paused = true
	game.session.world_replaced.connect(func(_world): observed_pause.append(game.session.paused))
	check(await game.load_game_async() == OK and game.session.tick == 43, "interactive load runs on a worker and commits state on the main thread")
	check(observed_pause == [false], "world-replaced observers and multiplayer see the restored pause state atomically")
	game.queue_free()
	await process_frame
	settings.autosave_interval_seconds = 300
	settings.save_before_quit = false

func _test_protected_startup():
	var settings = root.get_node("Settings")
	settings.saven_path = base.path_join("protected")
	settings.map_size = 16
	DirAccess.make_dir_recursive_absolute(settings.saven_path)
	var original = settings.saven_path.path_join(SaveService.LEGACY_FILE_NAME)
	var file = FileAccess.open(original, FileAccess.WRITE)
	file.store_string(JSON.stringify({"format": SaveService.FORMAT, "version": 999}))
	file.close()
	var original_hash = FileAccess.get_sha256(original)
	var game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	game.mod_roots.clear()
	root.add_child(game)
	await game.start_game()
	check(game.session.world != null and not game._automatic_saves_allowed, "failed startup exposes a fresh world with automatic writes disabled")
	check(await game.save_game_async() == ERR_FILE_CORRUPT, "manual save cannot shadow an unreadable original with a new database")
	check(FileAccess.get_sha256(original) == original_hash and not FileAccess.file_exists(settings.saven_path.path_join(SaveService.FILE_NAME)), "failed startup preserves original bytes and destination")
	check(await game.save_as(base.path_join("protected-copy")) == OK, "protected fresh world can save into a new destination")
	game.queue_free()
	await process_frame
	settings.map_size = 256

static func remove_tree(path: String) -> void:
	var directory = DirAccess.open(path)
	if not directory:
		return
	for name in directory.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	for name in directory.get_directories():
		remove_tree(path.path_join(name))
	DirAccess.remove_absolute(path)
