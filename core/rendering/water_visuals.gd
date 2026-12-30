class_name WaterVisuals
extends RefCounted

# Jess Hammer's water textures and packed masks for the terrain material.
# The original masks and shoreline drawings are packed without changing pixels.
const CYCLE_SECONDS = 240.0
const CAUSTICS = preload("res://asset/water/caustics.png")
const HIGHLIGHTS = preload("res://asset/water/caustic-highlights.png")
const SHORE_TILES = preload("res://asset/water/shore-tiles.png")
# TL/TR/BL/BR water bits -> Jess's original sixteen-pixel atlas coordinates.
const SHORE_LAYOUT = [Vector2i(7, 21), Vector2i(1, 1), Vector2i(0, 1), Vector2i(1, 6),
	Vector2i(1, 0), Vector2i(1, 3), Vector2i(1, 16), Vector2i(1, 14),
	Vector2i(0, 0), Vector2i(1, 18), Vector2i(0, 3), Vector2i(1, 12),
	Vector2i(1, 5), Vector2i(1, 10), Vector2i(1, 8), Vector2i(1, 20)]
const SHORE_FRAMES = 10
const SHORE_PIXELS = 16
static var _noise: Texture2D
static var _patterns: Texture2D

static func configure(material: ShaderMaterial, noise: Texture2D) -> void:
	material.set_shader_parameter("water_noise", noise)
	material.set_shader_parameter("water_patterns", pattern_texture())

static func pattern_texture() -> Texture2D:
	if _patterns:
		return _patterns
	# RG keeps Jess's caustic/highlight masks; BA stores all ten original
	# shoreline height/alpha poses, plus their maximum wetted footprint.
	var caustics = CAUSTICS.get_image()
	var highlights = HIGHLIGHTS.get_image()
	var shores = SHORE_TILES.get_image()
	assert(caustics.get_size() == highlights.get_size())
	caustics.convert(Image.FORMAT_RGBA8)
	highlights.convert(Image.FORMAT_RGBA8)
	shores.convert(Image.FORMAT_RGBA8)
	var base = caustics.get_data()
	var bright = highlights.get_data()
	var source = shores.get_data()
	var width = caustics.get_width()
	var pixels = PackedByteArray()
	pixels.resize(width * caustics.get_height() * 4)
	for index in range(pixels.size() / 4):
		pixels[index * 4] = base[index * 4 + 3]
		pixels[index * 4 + 1] = bright[index * 4 + 3]
	for key in range(SHORE_LAYOUT.size()):
		for frame in range(SHORE_FRAMES):
			var origin: Vector2i = SHORE_LAYOUT[key] * SHORE_PIXELS
			if key != 0 and key != 15:
				origin.x += frame * SHORE_PIXELS * 2
			for y in range(SHORE_PIXELS):
				for x in range(SHORE_PIXELS):
					var src = ((origin.y + y) * shores.get_width() + origin.x + x) * 4
					var dst = ((key * SHORE_PIXELS + y) * width + frame * SHORE_PIXELS + x) * 4
					pixels[dst + 2] = source[src]
					pixels[dst + 3] = source[src + 3]
					# A recurrent shore remains damp after the water retreats.
					var peak = ((key * SHORE_PIXELS + y) * width + SHORE_FRAMES * SHORE_PIXELS + x) * 4
					pixels[peak + 3] = maxi(pixels[peak + 3], source[src + 3])
	_patterns = ImageTexture.create_from_image(Image.create_from_data(width, caustics.get_height(), false, Image.FORMAT_RGBA8, pixels))
	return _patterns

static func noise_texture() -> Texture2D:
	if _noise:
		return _noise
	# Match the four NoiseTexture2D inputs in Jess's WaterMaterial. One RGBA8
	# texture replaces four greyscale samplers. Baking happens only once.
	var channels: Array[Image] = []
	for index in range(4):
		var noise = FastNoiseLite.new()
		noise.seed = 1 if index == 3 else 0
		noise.frequency = [0.0021, 0.02, 0.001, 0.0012][index]
		noise.fractal_octaves = [3, 2, 4, 4][index]
		if index >= 2:
			noise.fractal_lacunarity = 4.0
			noise.fractal_gain = 1.0
		channels.append(noise.get_seamless_image(512, 512, false, false, 0.2 if index < 2 else 0.1, index != 0))
	var image = Image.create(512, 512, false, Image.FORMAT_RGBA8)
	for y in range(512):
		for x in range(512):
			image.set_pixel(x, y, Color(channels[0].get_pixel(x, y).r, channels[1].get_pixel(x, y).r, channels[2].get_pixel(x, y).r, channels[3].get_pixel(x, y).r))
	# The chart minifies the paper grain as the camera pulls away.
	image.generate_mipmaps()
	_noise = ImageTexture.create_from_image(image)
	return _noise
