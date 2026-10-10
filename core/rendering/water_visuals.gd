class_name WaterVisuals
extends RefCounted

# One small seamless noise texture, compiled once on the main thread. Cached
# textures replace per-fragment fractal noise without adding bitmap assets.
static func noise_texture() -> Texture2D:
	var noise = FastNoiseLite.new()
	noise.seed = 7351
	noise.frequency = 0.035
	noise.fractal_octaves = 3
	var first = noise.get_seamless_image(128, 128)
	noise.seed = 2819
	noise.frequency = 0.055
	noise.fractal_octaves = 2
	var second = noise.get_seamless_image(128, 128)
	var image = Image.create(128, 128, false, Image.FORMAT_RG8)
	for y in range(128):
		for x in range(128):
			image.set_pixel(x, y, Color(first.get_pixel(x, y).r, second.get_pixel(x, y).r, 0.0))
	return ImageTexture.create_from_image(image)
