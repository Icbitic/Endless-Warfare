class_name PlayerIdentity
extends RefCounted

# A private bearer credential. The server stores only its hash.
const PATH = "user://player.identity"

static func valid_profile(profile: String) -> bool:
	if profile.is_empty() or profile.length() > 48:
		return false
	for character in profile:
		if character not in "abcdefghijklmnopqrstuvwxyz0123456789_-":
			return false
	return true

static func profile_from_args(args: PackedStringArray) -> String:
	var index = args.find("--identity-profile")
	if index >= 0 and index + 1 < args.size() and valid_profile(args[index + 1]):
		return args[index + 1]
	return ""

static func load_local(profile: String = "") -> String:
	var path = PATH
	if valid_profile(profile):
		DirAccess.make_dir_recursive_absolute("user://identities")
		path = "user://identities/" + profile + ".identity"
	if FileAccess.file_exists(path):
		var value = FileAccess.get_file_as_string(path).strip_edges()
		if value.length() == 64 and value.is_valid_hex_number(false):
			return value
	var token = Crypto.new().generate_random_bytes(32).hex_encode()
	var file = FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(token)
		file.flush()
		file.close()
		if OS.has_feature("linux") or OS.has_feature("macos"):
			FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	return token
