class_name PlayerIdentity
extends RefCounted

# A private co-op credential, kept outside world saves. Online accounts can
# replace this identity provider without changing persisted island claims.
const PATH = "user://player.identity"

static func load_local() -> String:
	if FileAccess.file_exists(PATH):
		var value = FileAccess.get_file_as_string(PATH).strip_edges()
		if value.length() == 64 and value.is_valid_hex_number(false):
			return value
	var token = Crypto.new().generate_random_bytes(32).hex_encode()
	var file = FileAccess.open(PATH, FileAccess.WRITE)
	if file:
		file.store_string(token)
		file.flush()
	return token
