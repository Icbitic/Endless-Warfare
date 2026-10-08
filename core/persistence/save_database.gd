class_name SaveDatabase
extends RefCounted

const SCHEMA_VERSION = 1
const APPLICATION_ID = 0x45575356 # EWSV
const DEFAULT_RETENTION = 5
const MAX_RETENTION = 16
const MAX_METADATA_BYTES = 20 * 1024 * 1024
const MAX_DATABASE_BYTES = 2 * 1024 * 1024 * 1024
const MAX_CHECKPOINT_BYTES = SaveService.MAX_FILE_BYTES
const SCHEMA = """
CREATE TABLE save_info (singleton INTEGER PRIMARY KEY CHECK(singleton=1), format TEXT NOT NULL, database_id TEXT NOT NULL) STRICT;
CREATE TABLE blobs (hash TEXT PRIMARY KEY CHECK(length(hash)=64), raw_size INTEGER NOT NULL CHECK(raw_size>0), payload_hash TEXT NOT NULL CHECK(length(payload_hash)=64), payload BLOB NOT NULL) STRICT;
CREATE TABLE checkpoints (id INTEGER PRIMARY KEY AUTOINCREMENT, created_utc TEXT NOT NULL, meta_hash TEXT NOT NULL REFERENCES blobs(hash), manifest TEXT NOT NULL, chunk_count INTEGER NOT NULL CHECK(chunk_count>=0)) STRICT;
CREATE TABLE checkpoint_chunks (checkpoint INTEGER NOT NULL REFERENCES checkpoints(id) ON DELETE CASCADE, x INTEGER NOT NULL CHECK(x>=0 AND x<128), y INTEGER NOT NULL CHECK(y>=0 AND y<128), hash TEXT NOT NULL REFERENCES blobs(hash), PRIMARY KEY(checkpoint,x,y)) STRICT;
CREATE INDEX chunk_blob_reference ON checkpoint_chunks(hash);
"""

var _db: SQLite
var _failure: Dictionary = {}
var _cached_world_id: int = 0
var _prepared: Dictionary = {}

func head(directory: String) -> Dictionary:
	var path = directory.path_join(SaveService.FILE_NAME)
	if not FileAccess.file_exists(path):
		if FileAccess.file_exists(path + ".bak"):
			return SaveService.failure(ERR_FILE_CORRUPT, "Primary save is missing; load the backup into a new save directory.")
		return {"error": OK, "token": {}}
	if not _open(path, false):
		return _failure
	var result = _token() if _schema(false) else _failure
	_close()
	return result

# Called on one worker at a time. The immutable capture owns all its buffers.
func write(directory: String, capture: Dictionary, expected: Dictionary, retention: int = DEFAULT_RETENTION) -> Dictionary:
	var started = Time.get_ticks_usec()
	var prepared = _prepare(capture)
	if prepared.error != OK:
		return prepared
	var error = DirAccess.make_dir_recursive_absolute(directory)
	if error != OK:
		return SaveService.failure(error, "Cannot create save directory: " + directory)
	var path = directory.path_join(SaveService.FILE_NAME)
	if not FileAccess.file_exists(path) and FileAccess.file_exists(path + ".bak"):
		return SaveService.failure(ERR_FILE_CORRUPT, "Refusing to replace a missing primary with an unrelated save.")
	if not _open(path, true):
		return _failure
	var result = _write_transaction(prepared, expected, clampi(retention, 2, MAX_RETENTION))
	if result.error == OK:
		# COMMIT is the success boundary. Backup failure is a separate warning;
		# never report a committed save as failed or erase the previous backup.
		var backup = _backup(path, capture.registry)
		if backup.error != OK:
			result.warning = "Saved successfully, but backup refresh failed: " + backup.message
		result.duration_usec = Time.get_ticks_usec() - started
		result.capture_usec = capture.capture_usec
		result.copied_chunks = capture.copied_chunks
		result.encoded_chunks = prepared.encoded_chunks
	_close()
	return result

func _prepare(capture: Dictionary) -> Dictionary:
	var context = SaveService.begin_decode(capture.metadata, capture.registry)
	if context.error != OK:
		return context
	var world: WorldData = context.world
	if capture.world_id != _cached_world_id:
		_prepared.clear()
		_cached_world_id = capture.world_id
	var next_cache: Dictionary = {}
	var chunks: Array = []
	var encoded = 0
	var total_bytes = 0
	var mapping_digest = ModData.digest(context.mapping)
	var count = ceili(float(world.map_size) / WorldTypes.CHUNK_SIZE)
	if capture.chunks.size() > count * count:
		return SaveService.failure(ERR_INVALID_DATA, "Too many captured chunks")
	for record in capture.chunks:
		var coords: Vector2i = record.coords
		if coords.x < 0 or coords.y < 0 or coords.x >= count or coords.y >= count or world.chunks.has(coords):
			return SaveService.failure(ERR_INVALID_DATA, "Invalid/duplicate captured chunk coordinate")
		var entry: Dictionary = _prepared.get(coords, {})
		var signature = record.signature + ":%d:" % world.map_size + mapping_digest
		if entry.get("signature") != signature:
			var restored = SaveService.restore_chunk(world, coords, record.terrain, record.objects, context.mapping)
			if restored.error != OK:
				return restored
			entry = {"signature": signature, "chunk": restored.chunk, "blob": SaveChunkCodec.pack(SaveChunkCodec.encode(record.terrain, record.objects))}
			encoded += 1
		else:
			world.chunks[coords] = entry.chunk
		next_cache[coords] = entry
		total_bytes += entry.blob.raw_size
		if total_bytes > MAX_CHECKPOINT_BYTES:
			return SaveService.failure(ERR_OUT_OF_MEMORY, "Checkpoint exceeds supported size")
		chunks.append({"coords": coords, "blob": entry.blob})
	var complete = SaveService.finish_decode(context)
	if complete.error != OK:
		return complete
	var metadata = JSON.stringify(capture.metadata, "", true, true).to_utf8_buffer()
	if metadata.size() > MAX_METADATA_BYTES or metadata.size() + total_bytes > MAX_CHECKPOINT_BYTES:
		return SaveService.failure(ERR_OUT_OF_MEMORY, "Checkpoint metadata exceeds supported size")
	chunks.sort_custom(func(a, b): return a.coords.y * 128 + a.coords.x < b.coords.y * 128 + b.coords.x)
	_prepared = next_cache
	return {"error": OK, "metadata": SaveChunkCodec.pack(metadata), "chunks": chunks, "encoded_chunks": encoded}

func _write_transaction(prepared: Dictionary, expected: Dictionary, retention: int) -> Dictionary:
	if not _schema(true):
		return _failure
	if not _query("PRAGMA journal_mode=WAL") or str(_db.query_result[0].journal_mode) != "wal":
		return _failure if not _failure.is_empty() else SaveService.failure(ERR_UNAVAILABLE, "Save filesystem does not support WAL")
	if not _query("PRAGMA page_size"):
		return _failure
	var maximum_pages = MAX_DATABASE_BYTES / int(_db.query_result[0].page_size)
	if not _query("PRAGMA max_page_count=%d; PRAGMA journal_size_limit=67108864; PRAGMA synchronous=FULL; PRAGMA fullfsync=ON; PRAGMA checkpoint_fullfsync=ON; PRAGMA wal_autocheckpoint=256;" % maximum_pages):
		return _failure
	if not _query("BEGIN IMMEDIATE"):
		return _failure
	var result = _insert_checkpoint(prepared, expected, retention)
	if result.error != OK:
		_db.query("ROLLBACK")
		return result
	if not _query("COMMIT"):
		var failure = _failure
		_db.query("ROLLBACK")
		return failure
	result.committed = true
	return result

func _insert_checkpoint(prepared: Dictionary, expected: Dictionary, retention: int) -> Dictionary:
	var current = _token()
	if current.error != OK:
		return current
	if (expected.is_empty() and current.token.checkpoint != 0) or (not expected.is_empty() and expected != current.token):
		return SaveService.failure(ERR_ALREADY_IN_USE, "Another game instance changed this save. Load it again or use a new save directory.")
	if not _put_blob(prepared.metadata):
		return _failure
	var created = Time.get_datetime_string_from_system(true)
	if not _query("INSERT INTO checkpoints(created_utc,meta_hash,manifest,chunk_count) VALUES(?,?,?,?)", [created, prepared.metadata.hash, "", prepared.chunks.size()]):
		return _failure
	var checkpoint: int = _db.last_insert_rowid
	var references: Array = []
	var inserted = 0
	for entry in prepared.chunks:
		if not _put_blob(entry.blob):
			return _failure
		inserted += _last_blob_inserted
		var coords: Vector2i = entry.coords
		references.append([coords.x, coords.y, entry.blob.hash])
		if not _query("INSERT INTO checkpoint_chunks(checkpoint,x,y,hash) VALUES(?,?,?,?)", [checkpoint, coords.x, coords.y, entry.blob.hash]):
			return _failure
	var manifest = _manifest(checkpoint, created, prepared.metadata.hash, references)
	if not _query("UPDATE checkpoints SET manifest=? WHERE id=?", [manifest, checkpoint]):
		return _failure
	if not _query("DELETE FROM checkpoints WHERE id NOT IN (SELECT id FROM checkpoints ORDER BY id DESC LIMIT ?)", [retention]):
		return _failure
	if not _query("DELETE FROM blobs WHERE hash NOT IN (SELECT meta_hash FROM checkpoints UNION SELECT hash FROM checkpoint_chunks)"):
		return _failure
	return {"error": OK, "token": {"database_id": current.token.database_id, "checkpoint": checkpoint}, "checkpoint": checkpoint, "stored_chunks": inserted, "reused_chunks": prepared.chunks.size() - inserted}

var _last_blob_inserted: int = 0

func _put_blob(blob: Dictionary) -> bool:
	if not _query("INSERT OR IGNORE INTO blobs(hash,raw_size,payload_hash,payload) VALUES(?,?,?,?)", [blob.hash, blob.raw_size, blob.payload_hash, blob.payload]):
		return false
	if not _query("SELECT changes() AS count"):
		return false
	_last_blob_inserted = int(_db.query_result[0].count)
	if _last_blob_inserted == 0:
		# Do not let a damaged reused blob contaminate another checkpoint.
		var checked = _blob(blob.hash, maxi(MAX_METADATA_BYTES, SaveChunkCodec.MAX_RAW_BYTES))
		if checked.error != OK:
			_failure = checked
			return false
	return true

func load_game(directory: String, registry: ContentRegistry) -> Dictionary:
	var path = directory.path_join(SaveService.FILE_NAME)
	var result = _load_path(path, registry)
	if result.error == OK or not SaveService.recoverable(result.error) or not FileAccess.file_exists(path + ".bak"):
		return result
	var backup = SaveDatabase.new()._load_path(path + ".bak", registry)
	if backup.error == OK:
		backup.recovered = true
		backup.write_blocked = true
		backup.warning = "Recovered the independent backup. The damaged primary is preserved; use saveas to continue saving."
		return backup
	return result

func _load_path(path: String, registry: ContentRegistry) -> Dictionary:
	if not _open(path, false):
		return _failure
	var result = _load_open(registry)
	_close()
	if result.error == OK:
		result.source = path
	return result

func _load_open(registry: ContentRegistry) -> Dictionary:
	if not _schema(false) or not _query("BEGIN"):
		return _failure
	var result = _read_checkpoints(registry)
	_db.query("ROLLBACK")
	return result

func _read_checkpoints(registry: ContentRegistry) -> Dictionary:
	if not _query("PRAGMA quick_check(1)"):
		return _failure
	if _db.query_result.size() != 1 or str(_db.query_result[0].get("quick_check", "")) != "ok":
		return SaveService.failure(ERR_FILE_CORRUPT, "SQLite integrity check failed")
	var current = _token()
	if current.error != OK:
		return current
	if not _query("SELECT id,created_utc,meta_hash,manifest,chunk_count FROM checkpoints ORDER BY id DESC LIMIT ?", [MAX_RETENTION]):
		return _failure
	var checkpoints: Array = _db.query_result.duplicate(true)
	if checkpoints.is_empty():
		return SaveService.failure(ERR_FILE_CORRUPT, "No committed checkpoint")
	var first_failure = {}
	for checkpoint in checkpoints:
		var result = _read_checkpoint(checkpoint, registry)
		if result.error == OK:
			result.token = current.token
			result.checkpoint = int(checkpoint.id)
			result.recovered = checkpoint.id != current.token.checkpoint
			if result.recovered:
				result.warning = "Recovered checkpoint %d after a corrupt newer checkpoint. Automatic saving is disabled until a manual save." % checkpoint.id
			return result
		if first_failure.is_empty():
			first_failure = result
		if not SaveService.recoverable(result.error):
			return result
	return first_failure

func _read_checkpoint(checkpoint: Dictionary, registry: ContentRegistry) -> Dictionary:
	if not SaveService.integer(checkpoint.id, 1, 9007199254740991) or not SaveService.integer(checkpoint.chunk_count, 0, 16384) or not checkpoint.created_utc is String:
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid checkpoint metadata")
	var metadata = _blob(checkpoint.meta_hash, MAX_METADATA_BYTES)
	if metadata.error != OK:
		return metadata
	var parser = JSON.new()
	if parser.parse(metadata.raw.get_string_from_utf8()) != OK:
		return SaveService.failure(ERR_FILE_CORRUPT, "Malformed checkpoint metadata")
	var context = SaveService.begin_decode(parser.data, registry)
	if context.error != OK:
		return context
	if parser.data.world.has("chunks"):
		return SaveService.failure(ERR_FILE_CORRUPT, "Database metadata cannot embed chunk records")
	var world: WorldData = context.world
	var limit = ceili(float(world.map_size) / WorldTypes.CHUNK_SIZE)
	if checkpoint.chunk_count > limit * limit:
		return SaveService.failure(ERR_FILE_CORRUPT, "Checkpoint has too many chunks")
	if not _query("SELECT x,y,hash FROM checkpoint_chunks WHERE checkpoint=? ORDER BY y,x LIMIT 16385", [checkpoint.id]):
		return _failure
	var rows: Array = _db.query_result.duplicate(true)
	if rows.size() != checkpoint.chunk_count:
		return SaveService.failure(ERR_FILE_CORRUPT, "Checkpoint chunk count mismatch")
	var references: Array = []
	var total_bytes: int = metadata.raw.size()
	for row in rows:
		if not SaveService.integer(row.x, 0, limit - 1) or not SaveService.integer(row.y, 0, limit - 1):
			return SaveService.failure(ERR_FILE_CORRUPT, "Invalid checkpoint chunk coordinate")
		references.append([row.x, row.y, row.hash])
	if _manifest(checkpoint.id, checkpoint.created_utc, checkpoint.meta_hash, references) != checkpoint.manifest:
		return SaveService.failure(ERR_FILE_CORRUPT, "Checkpoint manifest checksum mismatch")
	for row in rows:
		var blob = _blob(row.hash, SaveChunkCodec.MAX_RAW_BYTES)
		if blob.error != OK:
			return blob
		total_bytes += blob.raw.size()
		if total_bytes > MAX_CHECKPOINT_BYTES:
			return SaveService.failure(ERR_FILE_CORRUPT, "Checkpoint exceeds size budget")
		var decoded = SaveChunkCodec.decode(blob.raw)
		if decoded.error != OK:
			return decoded
		var restored = SaveService.restore_chunk(world, Vector2i(row.x, row.y), decoded.terrain, decoded.objects, context.mapping)
		if restored.error != OK:
			return restored
	return SaveService.finish_decode(context)

func _blob(hash: Variant, maximum: int) -> Dictionary:
	# Bound BLOB extraction inside SQL, before the extension allocates a buffer.
	if not hash is String or hash.length() != 64 or not hash.is_valid_hex_number(false):
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid blob digest")
	if not _query("SELECT raw_size,payload_hash, CASE WHEN length(payload)<=? THEN payload ELSE NULL END AS payload FROM blobs WHERE hash=?", [maximum + 1024, hash]):
		return _failure
	if _db.query_result.size() != 1:
		return SaveService.failure(ERR_FILE_CORRUPT, "Missing checkpoint blob")
	var row: Dictionary = _db.query_result[0]
	return SaveChunkCodec.unpack(hash, row.raw_size, row.payload, maximum, row.payload_hash)

func _backup(path: String, registry: ContentRegistry) -> Dictionary:
	# Reserve the writer slot during publication so an older process cannot
	# publish its backup after a newer process. Copy through SQLite, never cp WAL.
	if not _query("BEGIN IMMEDIATE"):
		return _failure
	var temporary = path + ".backup-" + Crypto.new().generate_random_bytes(8).hex_encode() + ".tmp"
	var source = SaveDatabase.new()
	var result = {"error": OK}
	if not source._open(path, false):
		result = source._failure
	elif not source._db.backup_to(temporary):
		result = SaveService.failure(ERR_FILE_CANT_WRITE, "SQLite backup could not be written")
	source._close()
	if result.error == OK:
		var destination = SaveDatabase.new()
		if not destination._open(temporary, true):
			result = destination._failure
		elif not destination._query("PRAGMA synchronous=FULL; PRAGMA fullfsync=ON; PRAGMA journal_mode=DELETE;"):
			result = destination._failure
		destination._close()
	if result.error == OK:
		var validated = SaveDatabase.new()._load_path(temporary, registry)
		if validated.error != OK or validated.recovered:
			result = SaveService.failure(ERR_FILE_CORRUPT, "Backup validation failed")
	if result.error == OK:
		var error = DirAccess.rename_absolute(temporary, path + ".bak")
		if error != OK:
			result = SaveService.failure(error, "Cannot publish verified backup")
		else:
			_remove_abandoned_backups(path)
	_db.query("ROLLBACK")
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(temporary + suffix):
			DirAccess.remove_absolute(temporary + suffix)
	return result

func _remove_abandoned_backups(path: String) -> void:
	# Only after a verified backup is published, while still holding the writer
	# slot. Unpublished backups can be left by process death during copying.
	var directory = DirAccess.open(path.get_base_dir())
	var prefix = path.get_file() + ".backup-"
	for name in directory.get_files():
		if not name.begins_with(prefix) or not name.ends_with(".tmp"):
			continue
		var nonce = name.substr(prefix.length(), name.length() - prefix.length() - 4)
		if nonce.length() != 16 or not nonce.is_valid_hex_number(false):
			continue
		for suffix in ["", "-wal", "-shm", "-journal"]:
			var candidate = path.get_base_dir().path_join(name) + suffix
			if FileAccess.file_exists(candidate):
				DirAccess.remove_absolute(candidate)

func _open(path: String, writable: bool) -> bool:
	_failure = {}
	var exists = FileAccess.file_exists(path)
	if not exists and not writable:
		_failure = SaveService.failure(ERR_FILE_NOT_FOUND, "Save not found: " + path)
		return false
	if exists:
		var file = FileAccess.open(path, FileAccess.READ)
		if not file:
			_failure = SaveService.failure(FileAccess.get_open_error(), "Cannot read save: " + path)
			return false
		if file.get_length() < 100 or file.get_length() > MAX_DATABASE_BYTES or file.get_buffer(16).get_string_from_ascii() != "SQLite format 3":
			_failure = SaveService.failure(ERR_FILE_CORRUPT, "Invalid database header/size: " + path)
			return false
	_db = SQLite.new()
	_db.verbosity_level = 0
	_db.foreign_keys = true
	# Use SQLite's native VFS for locking and WAL. The plugin's read_only flag
	# selects Godot's resource VFS, which is only appropriate for packed assets.
	var absolute = ProjectSettings.globalize_path(path)
	var uri = "file:" + absolute.replace("\\", "/").uri_encode().replace("%2F", "/").replace("%3A", ":")
	_db.path = uri + "?mode=" + (("rw" if exists else "rwc") if writable else "ro")
	if not _db.open_db():
		_failure = SaveService.failure(ERR_FILE_CANT_OPEN, "Cannot open SQLite save: " + path)
		_close()
		return false
	if not _query("PRAGMA busy_timeout=500; PRAGMA trusted_schema=OFF; PRAGMA cache_size=-8192; PRAGMA temp_store=MEMORY;"):
		_close()
		return false
	return true

func _schema(create: bool) -> bool:
	if not _query("PRAGMA user_version"):
		return false
	var version: int = _db.query_result[0].user_version
	if version == 0 and create:
		if not _query("BEGIN IMMEDIATE"):
			return false
		# Another instance may have initialized the database while we waited.
		if not _query("PRAGMA user_version"):
			_db.query("ROLLBACK")
			return false
		version = int(_db.query_result[0].user_version)
		if version == 0:
			if not _query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' LIMIT 1"):
				_db.query("ROLLBACK")
				return false
			if not _db.query_result.is_empty():
				_failure = SaveService.failure(ERR_FILE_UNRECOGNIZED, "Database is not an Endless Warfare save")
				_db.query("ROLLBACK")
				return false
			version = SCHEMA_VERSION
			if not _query(SCHEMA) or not _query("INSERT INTO save_info VALUES(1,?,?)", [SaveService.FORMAT, Crypto.new().generate_random_bytes(16).hex_encode()]) or not _query("PRAGMA application_id=%d; PRAGMA user_version=%d;" % [APPLICATION_ID, SCHEMA_VERSION]):
				_db.query("ROLLBACK")
				return false
		if not _query("COMMIT"):
			_db.query("ROLLBACK")
			return false
	if version != SCHEMA_VERSION:
		_failure = SaveService.failure(ERR_FILE_UNRECOGNIZED, "Unsupported save database schema: %d" % version)
		return false
	if not _query("PRAGMA application_id"):
		return false
	if _db.query_result[0].application_id != APPLICATION_ID:
		_failure = SaveService.failure(ERR_FILE_UNRECOGNIZED, "Database application ID mismatch")
		return false
	return true

func _token() -> Dictionary:
	if not _query("SELECT format,database_id,(SELECT coalesce(max(id),0) FROM checkpoints) AS checkpoint FROM save_info WHERE singleton=1"):
		return _failure
	if _db.query_result.size() != 1:
		return SaveService.failure(ERR_FILE_CORRUPT, "Missing save identity")
	var row: Dictionary = _db.query_result[0]
	if row.format != SaveService.FORMAT or not row.database_id is String or row.database_id.length() != 32 or not row.database_id.is_valid_hex_number(false) or not SaveService.integer(row.checkpoint, 0, 9007199254740991):
		return SaveService.failure(ERR_FILE_CORRUPT, "Invalid save identity")
	return {"error": OK, "token": {"database_id": str(row.database_id), "checkpoint": int(row.checkpoint)}}

static func _manifest(checkpoint: int, created: String, metadata_hash: String, references: Array) -> String:
	return ModData.digest({"checkpoint": checkpoint, "created": created, "metadata": metadata_hash, "chunks": references})

func _query(sql: String, bindings: Array = []) -> bool:
	if _db.query_with_bindings(sql, bindings):
		return true
	var message: String = _db.error_message
	var error = ERR_FILE_CANT_WRITE
	if "locked" in message or "busy" in message:
		error = ERR_BUSY
	elif "malformed" in message or "not a database" in message or "no such" in message:
		error = ERR_FILE_CORRUPT
	_failure = SaveService.failure(error, "SQLite: " + message)
	return false

func _close() -> void:
	if _db:
		_db.close_db()
		_db = null
