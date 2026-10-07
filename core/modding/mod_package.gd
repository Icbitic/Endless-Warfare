class_name ModPackage
extends RefCounted

const MAX_FILES = 2048
const MAX_BYTES = 64 * 1024 * 1024
const CONTENT_EXTENSIONS = ["json", "png", "svg", "ogg", "wav", "txt", "md"]
var root: String
var manifest: Dictionary
var files: Dictionary = {}
var message: String = ""
var _total_bytes: int = 0

func open(path: String, game_version: String) -> Error:
	root = path.get_base_dir()
	var file = FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > ModData.MAX_VALUE_BYTES:
		return fail(ERR_FILE_CORRUPT, "Cannot read manifest")
	var value: Variant = JSON.parse_string(file.get_as_text())
	if not valid_manifest(value):
		return fail(ERR_INVALID_DATA, "Invalid schema-2 manifest")
	manifest = value
	if not manifest.get("enabled", true):
		return OK
	var compatible = false
	for version in manifest.game_versions:
		compatible = compatible or game_version.match(version)
	if not compatible:
		return fail(ERR_UNAVAILABLE, "Unsupported game version " + game_version)
	return _scan("", 0)

static func valid_manifest(value: Variant) -> bool:
	if not value is Dictionary or value.get("schema_version") != 2 or not ModData.identifier(value.get("id")) or value.id == "core":
		return false
	if not value.get("version") is String or value.version.is_empty() or value.version.length() > 64 or value.get("kind") not in ["content", "code"]:
		return false
	if value.get("content_schema", 1) != ModData.CONTENT_VERSION or not value.get("enabled", true) is bool:
		return false
	if not value.get("game_versions") is Array or value.game_versions.is_empty():
		return false
	for version in value.game_versions:
		if not version is String or version.is_empty():
			return false
	if not value.get("definitions", []) is Array or not value.get("dependencies", []) is Array or not value.get("load_after", []) is Array:
		return false
	for path in value.get("definitions", []):
		if not ModData.relative_path(path) or not path.ends_with(".json"):
			return false
	var seen = {}
	for dependency in value.get("dependencies", []):
		if not dependency is Dictionary or not ModData.identifier(dependency.get("id")) or dependency.id == value.id or seen.has(dependency.id) or not dependency.get("version", "*") is String:
			return false
		seen[dependency.id] = true
	for id in value.get("load_after", []):
		if not ModData.identifier(id) or id == value.id:
			return false
	if value.kind == "code":
		return value.get("scripting_api") == ModData.API_VERSION and ModData.relative_path(value.get("entry_script")) and value.entry_script.ends_with(".gd")
	return not value.has("entry_script") and not value.has("scripting_api") and not value.has("pack")

func _scan(relative: String, depth: int) -> Error:
	if depth > 8:
		return fail(ERR_INVALID_DATA, "Mod directory nesting exceeds 8 levels")
	var directory = DirAccess.open(root.path_join(relative))
	if not directory:
		return fail(ERR_FILE_BAD_PATH, "Cannot open mod directory")
	var entries = directory.get_files()
	entries.append_array(directory.get_directories())
	entries.sort()
	for name in entries:
		if name.begins_with(".") or name.ends_with(".uid") or name.ends_with(".import"):
			continue
		var local = relative.path_join(name) if not relative.is_empty() else name
		if directory.is_link(name):
			return fail(ERR_INVALID_DATA, "Symlinks are not supported: " + local)
		if directory.dir_exists(name):
			var error = _scan(local, depth + 1)
			if error != OK:
				return error
			continue
		if manifest.kind == "content" and not name.get_extension().to_lower() in CONTENT_EXTENSIONS:
			return fail(ERR_UNAUTHORIZED, "Content mod contains executable/unsupported resource: " + local)
		var file = FileAccess.open(root.path_join(local), FileAccess.READ)
		if not file or files.size() >= MAX_FILES or _total_bytes + file.get_length() > MAX_BYTES:
			return fail(ERR_OUT_OF_MEMORY, "Mod exceeds file/size limits")
		var bytes = file.get_buffer(file.get_length())
		_total_bytes += bytes.size()
		files[local] = bytes
	return OK

func json_file(path: String) -> Variant:
	return JSON.parse_string(files[path].get_string_from_utf8()) if files.has(path) else null

func content_hash() -> String:
	var hashes = {}
	for path in files:
		if path == "info.json" or path.to_lower() == "readme.md":
			continue
		var hash_context = HashingContext.new()
		hash_context.start(HashingContext.HASH_SHA256)
		hash_context.update(files[path])
		hashes[path] = hash_context.finish().hex_encode()
	var metadata = manifest.duplicate(true)
	metadata.erase("enabled")
	return ModData.digest({"manifest": metadata, "files": hashes})

func payload_bytes() -> int:
	return _total_bytes

func load_script(path: String) -> Script:
	if not ModData.relative_path(path) or not path.ends_with(".gd") or not files.has(path):
		return null
	# Code mods are trusted code. Loading arbitrary resources is never used for content.
	return ResourceLoader.load(root.path_join(path), "GDScript", ResourceLoader.CACHE_MODE_IGNORE) as Script

func fail(error: Error, detail: String) -> Error:
	message = detail
	return error
