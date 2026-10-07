extends SceneTree

# Lossless build from immutable source backups. Only the documented ground-cast
# shadow colors are removed; object shading, dimensions and atlas UVs stay exact.
const BACKUP = "res://asset/originals/before-dynamic-shadows/"
var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHADOW_ASSET: " + message)

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(BACKUP + "manifest.json"))
	var colors: Array[int] = []
	for rgba in manifest.removed_rgba:
		colors.append(Color8(rgba[0], rgba[1], rgba[2], rgba[3]).to_rgba32())
	var verify_only = "--check" in OS.get_cmdline_user_args()
	for entry in manifest.assets:
		var source_path = BACKUP + entry.backup
		check(FileAccess.get_sha256(source_path) == entry.sha256, "original backup hash: " + entry.backup)
		var original = Image.load_from_file(source_path)
		check(original != null and not original.is_empty(), "original backup loads: " + entry.backup)
		if original == null or original.is_empty():
			continue
		original.convert(Image.FORMAT_RGBA8)
		var cleaned: Image = original.duplicate()
		var removed = 0
		for y in range(original.get_height()):
			for x in range(original.get_width()):
				if original.get_pixel(x, y).to_rgba32() in colors:
					cleaned.set_pixel(x, y, Color.TRANSPARENT)
					removed += 1
		check(removed == entry.removed_pixels, "documented removal count: " + entry.backup)
		var target = "res://" + entry.asset
		if verify_only:
			var actual = Image.load_from_file(target)
			check(actual != null and not actual.is_empty(), "cleaned asset loads: " + entry.asset)
			if actual != null and not actual.is_empty():
				actual.convert(Image.FORMAT_RGBA8)
				check(actual.get_size() == original.get_size() and actual.get_data() == cleaned.get_data(), "every non-shadow texel is unchanged: " + entry.asset)
		elif failures == 0:
			check(cleaned.save_png(target) == OK, "cleaned asset saves: " + entry.asset)
		print("SHADOW_ASSET ", entry.asset, " removed=", removed, " original_sha256=", entry.sha256)
	print("SHADOW_ASSET_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
