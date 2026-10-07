class_name ModLoader
extends RefCounted

# Discover and validate the complete set before registering code or committing it.
# A failure returns no configuration, so callers keep their existing session.
func build(roots: Array[String], game_version: String) -> Dictionary:
	var packages: Dictionary = {}
	var total_bytes = 0
	for root_path in roots:
		if not DirAccess.dir_exists_absolute(root_path):
			continue
		var directory = DirAccess.open(root_path)
		var folders = directory.get_directories()
		folders.sort()
		for folder in folders:
			if folder.begins_with("."):
				continue
			if directory.is_link(folder):
				return failure(ERR_INVALID_DATA, "Mod folders cannot be symlinks: " + folder)
			var path = root_path.path_join(folder).path_join("info.json")
			if not FileAccess.file_exists(path):
				continue
			var package = ModPackage.new()
			var error = package.open(path, game_version)
			if error != OK:
				return failure(error, path + ": " + package.message)
			if not package.manifest.get("enabled", true):
				continue
			if packages.has(package.manifest.id):
				return failure(ERR_ALREADY_EXISTS, "Duplicate mod: " + package.manifest.id)
			total_bytes += package.payload_bytes()
			if packages.size() >= 256 or total_bytes > 256 * 1024 * 1024:
				return failure(ERR_OUT_OF_MEMORY, "Mod set exceeds 256 mods or 256 MiB")
			packages[package.manifest.id] = package
	var order: Array[String] = []
	var pending = packages.keys()
	pending.sort()
	while not pending.is_empty():
		var progressed = false
		for id in pending.duplicate():
			var package: ModPackage = packages[id]
			var waiting = false
			for dependency in package.manifest.get("dependencies", []):
				if not packages.has(dependency.id) or not String(packages[dependency.id].manifest.version).match(dependency.get("version", "*")):
					return failure(ERR_DOES_NOT_EXIST, "Missing/incompatible dependency " + dependency.id + " required by " + id)
				waiting = waiting or pending.has(dependency.id)
			for before in package.manifest.get("load_after", []):
				waiting = waiting or pending.has(before)
			if waiting:
				continue
			order.append(id)
			pending.erase(id)
			progressed = true
		if not progressed:
			return failure(ERR_CYCLIC_LINK, "Cyclic mod dependency/load order: " + ", ".join(pending))
	var config = ModConfiguration.new()
	var profile = []
	for id in order:
		var package: ModPackage = packages[id]
		for path in package.manifest.get("definitions", []):
			var document: Variant = package.json_file(path)
			if not document is Dictionary or document.get("schema_version") != 1 or not document.get("tiles") is Array:
				return failure(ERR_INVALID_DATA, id + ": invalid definitions " + path)
			for definition in document.tiles:
				var error = config.content.register_tile(id, definition)
				if error != OK:
					return failure(error, id + ": invalid/duplicate tile definition in " + path)
				if definition.get("behavior", "") != "" and not _can_reference(package, definition.behavior.split(":")[0]):
					return failure(ERR_UNAUTHORIZED, id + ": behavior owner must be a declared dependency")
			if not document.get("patches", []) is Array:
				return failure(ERR_INVALID_DATA, id + ": invalid patch array")
			for patch in document.get("patches", []):
				if not patch is Dictionary or not ModData.content_id(patch.get("target")) or not _can_reference(package, patch.target.split(":")[0]):
					return failure(ERR_UNAUTHORIZED, id + ": patch target must belong to core or a dependency")
				var error = config.content.patch_tile(id, patch.target, patch.get("changes"))
				if error != OK:
					return failure(error, id + ": invalid patch for " + patch.target)
				var behavior: Variant = patch.changes.get("behavior", "")
				if behavior != "" and not _can_reference(package, behavior.split(":")[0]):
					return failure(ERR_UNAUTHORIZED, id + ": patched behavior must belong to a dependency")
		for path in package.files:
			if path.get_extension().to_lower() in ["png", "svg"]:
				var bytes: PackedByteArray = package.files[path]
				var image = Image.new()
				var error = image.load_png_from_buffer(bytes) if path.ends_with(".png") else image.load_svg_from_buffer(bytes)
				if error != OK or image.get_width() > 1024 or image.get_height() > 1024 or image.is_empty():
					return failure(ERR_INVALID_DATA, id + ": invalid/oversized texture " + path)
				config.content.add_asset(id + "/" + path, bytes)
		profile.append({"id": id, "version": package.manifest.version, "kind": package.manifest.kind, "content_schema": ModData.CONTENT_VERSION, "scripting_api": ModData.API_VERSION if package.manifest.kind == "code" else 0, "hash": package.content_hash()})
	for id in order:
		var package: ModPackage = packages[id]
		if package.manifest.kind != "code":
			continue
		var script = package.load_script(package.manifest.entry_script)
		if not script or not script.can_instantiate():
			return failure(ERR_INVALID_DATA, id + ": cannot load entry script")
		var entry = script.new()
		if not entry is ModEntrypoint:
			return failure(ERR_INVALID_DATA, id + ": entry script must extend ModEntrypoint")
		entry.register(ModRegistration.new(config, package))
		if not config.errors.is_empty():
			return failure(ERR_INVALID_DATA, "; ".join(config.errors))
	var error = config.content.freeze(profile, config.behaviors)
	if error != OK:
		return failure(error, "Unresolved behavior or invalid base visual")
	# Validate atlas bounds up front, before a session or rendering job sees it.
	var visuals = TileVisuals.new(config.content)
	if not visuals.valid:
		return failure(ERR_INVALID_DATA, "Invalid texture region or atlas capacity exceeded")
	config.sealed = true
	return {"error": OK, "configuration": config, "message": "Loaded " + str(profile.size()) + " mods"}

func _can_reference(package: ModPackage, owner: String) -> bool:
	if owner == package.manifest.id or owner == "core":
		return true
	for dependency in package.manifest.get("dependencies", []):
		if dependency.id == owner:
			return true
	return false

static func failure(error: Error, message: String) -> Dictionary:
	return {"error": error, "message": message}
