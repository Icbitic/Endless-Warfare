extends SceneTree

# Raster size conversion only; the selected source artwork is kept unchanged.
const STAGING = "res://builds/branding/"
const SOURCE = "res://art/branding/ebbwoven.png"
const SIZES = [16, 24, 32, 48, 64, 128, 256, 512, 1024]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var source = Image.load_from_file(ProjectSettings.globalize_path(SOURCE))
	if source == null:
		push_error("Missing icon source artwork")
		quit(1)
		return
	source.convert(Image.FORMAT_RGBA8)
	# Sample every size from the original tile so the round corners and
	# narrow foam lines survive downsampling for the Dock.
	source.fix_alpha_edges()
	var iconset = STAGING + "Ebbwoven.iconset/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(iconset))
	for size in SIZES:
		var raster: Image = source.duplicate()
		raster.resize(size, size, Image.INTERPOLATE_LANCZOS)
		var path = STAGING + "ebbwoven-%d.png" % size
		if raster.save_png(path) != OK:
			push_error("Could not write " + path)
			quit(1)
			return
	# These are packaging inputs, not project resources.
	for size in [16, 32, 128, 256, 512]:
		for scale in [1, 2]:
			var pixels: int = size * scale
			var suffix = "@2x" if scale == 2 else ""
			var filename = "icon_%dx%d%s.png" % [size, size, suffix]
			var source_path = STAGING + "ebbwoven-%d.png" % pixels
			if DirAccess.copy_absolute(source_path, iconset + filename) != OK:
				push_error("Could not stage " + filename)
				quit(1)
				return
	print("ICON_SIZES_RESULT: PASS (9 PNG sizes)")
	quit()
