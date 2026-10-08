extends SceneTree

# Raster size conversion only; the selected source artwork is kept unchanged.
const BRANDING = "res://asset/branding/"
const SOURCE = BRANDING + "endless-warfare-compact-source.png"
const SIZES = [16, 24, 32, 48, 64, 128, 256, 512, 1024]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("Settings").save_before_quit = false
	var source = Image.load_from_file(ProjectSettings.globalize_path(SOURCE))
	if source == null:
		push_error("Missing icon source artwork")
		quit(1)
		return
	source.convert(Image.FORMAT_RGBA8)
	var full: Image = source.duplicate()
	var compact: Image = source.duplicate()
	# Both grids use the same emblem, keeping small sizes clear and larger
	# sizes faithful to the selected artwork without introducing smoothing.
	full.resize(128, 128, Image.INTERPOLATE_NEAREST)
	compact.resize(32, 32, Image.INTERPOLATE_NEAREST)
	for size in SIZES:
		var raster: Image = (compact if size <= 48 else full).duplicate()
		raster.resize(size, size, Image.INTERPOLATE_NEAREST)
		var path = BRANDING + "endless-warfare-%d.png" % size
		if raster.save_png(path) != OK:
			push_error("Could not write " + path)
			quit(1)
			return
	# These are packaging inputs, not project resources.
	var iconset = "res://builds/branding/EndlessWarfare.iconset/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(iconset))
	for size in [16, 32, 128, 256, 512]:
		for scale in [1, 2]:
			var pixels: int = size * scale
			var suffix = "@2x" if scale == 2 else ""
			var filename = "icon_%dx%d%s.png" % [size, size, suffix]
			var source_path = BRANDING + "endless-warfare-%d.png" % pixels
			if DirAccess.copy_absolute(source_path, iconset + filename) != OK:
				push_error("Could not stage " + filename)
				quit(1)
				return
	print("ICON_SIZES_RESULT: PASS (9 PNG sizes, nearest-neighbor pixel grids)")
	quit()
