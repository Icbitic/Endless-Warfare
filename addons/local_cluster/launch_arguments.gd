@tool
extends RefCounted

static func for_client(original: PackedStringArray, connection: PackedStringArray, profile: String) -> PackedStringArray:
	# Editor flags stay before --; only this tool's user options are replaced.
	var separator = original.find("--")
	var result = original.slice(0, separator) if separator >= 0 else original.duplicate()
	var user = original.slice(separator + 1) if separator >= 0 else PackedStringArray()
	result.append("--")
	var index = 0
	while index < user.size():
		if user[index] in ["--connect", "--tls-ca", "--identity-profile"]:
			index += 2
		elif user[index] == "--tls":
			index += 1
		else:
			result.append(user[index])
			index += 1
	result.append_array(connection)
	result.append_array(PackedStringArray(["--identity-profile", profile]))
	return result
