class_name WaterVisuals
extends RefCounted

# Shared by both render paths. Four independent channels drive flow, fading and
# specular patterns; no procedural noise loops run per fragment or per frame.
const CYCLE_SECONDS = 240.0
const CAUSTICS = preload("res://asset/water/caustics.png")
const CAUSTIC_HIGHLIGHTS = preload("res://asset/water/caustic-highlights.png")
const SAND = preload("res://asset/terrain/beach-sand.png")
static var _noise: Texture2D

static func configure(material: ShaderMaterial, noise: Texture2D) -> void:
	material.set_shader_parameter("water_noise", noise)
	material.set_shader_parameter("water_caustics", CAUSTICS)
	material.set_shader_parameter("water_caustic_highlights", CAUSTIC_HIGHLIGHTS)
	material.set_shader_parameter("water_sand", SAND)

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
