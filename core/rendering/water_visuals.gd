class_name WaterVisuals
extends RefCounted

# Shared by both render paths. Four independent channels drive swell groups,
# coast variation and foam; no procedural noise loops run per fragment or frame.
const CYCLE_SECONDS = 240.0
const CAUSTICS = preload("res://asset/water/caustics.png")
const HIGHLIGHTS = preload("res://asset/water/caustic-highlights.png")
static var _noise: Texture2D
static var _patterns: Texture2D

static func configure(material: ShaderMaterial, noise: Texture2D, seabed: Texture2D) -> void:
	material.set_shader_parameter("water_noise", noise)
	material.set_shader_parameter("water_patterns", pattern_texture())
	material.set_shader_parameter("water_seabed_atlas", seabed)
	material.set_shader_parameter("water_sand", SandSurfaceTexture.texture())

static func pattern_texture() -> Texture2D:
	if _patterns:
		return _patterns
	# Compatibility canvas reserves seven of the sixteen texture slots. With
	# its built-in atlas, at most eight custom samplers remain. Pack Jess's two
	# unchanged alpha masks into RG so the terrain mask cannot collide with a
	# reserved slot. This also quarters the pattern texture's resident bytes.
	var caustics = CAUSTICS.get_image()
	var highlights = HIGHLIGHTS.get_image()
	assert(caustics.get_size() == highlights.get_size())
	caustics.convert(Image.FORMAT_RGBA8)
	highlights.convert(Image.FORMAT_RGBA8)
	var base = caustics.get_data()
	var bright = highlights.get_data()
	var pixels = PackedByteArray()
	pixels.resize(caustics.get_width() * caustics.get_height() * 2)
	for index in range(pixels.size() / 2):
		pixels[index * 2] = base[index * 4 + 3]
		pixels[index * 2 + 1] = bright[index * 4 + 3]
	_patterns = ImageTexture.create_from_image(Image.create_from_data(caustics.get_width(), caustics.get_height(), false, Image.FORMAT_RG8, pixels))
	return _patterns

static func noise_texture() -> Texture2D:
	# TileVisuals is compiled on the main thread. Share immutable presentation
	# textures between worlds and previews rather than regenerating each channel.
	if _noise:
		return _noise
	var noise = FastNoiseLite.new()
	var channels: Array[Image] = []
	for index in range(4):
		noise.seed = [7351, 2819, 991, 4193][index]
		noise.frequency = [0.025, 0.043, 0.055, 0.049][index]
		noise.fractal_octaves = 2
		channels.append(noise.get_seamless_image(128, 128))
	var image = Image.create(128, 128, false, Image.FORMAT_RGBA8)
	for y in range(128):
		for x in range(128):
			image.set_pixel(x, y, Color(channels[0].get_pixel(x, y).r, channels[1].get_pixel(x, y).r, channels[2].get_pixel(x, y).r, channels[3].get_pixel(x, y).r))
	_noise = ImageTexture.create_from_image(image)
	return _noise
