class_name SandSurfaceTexture
extends RefCounted

# One immutable world-space pattern for both the beach and submerged sediment.
# Build it once, never per chunk or frame. The authored source remains intact.
const SIZE = 256
static var _texture: Texture2D

static func texture() -> Texture2D:
	if _texture:
		return _texture
	var noise = FastNoiseLite.new()
	noise.seed = 18271
	noise.frequency = 1.0 / 192.0
	noise.fractal_octaves = 2
	var broad = noise.get_seamless_image(SIZE, SIZE)
	var image = Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var sand_paint = TerrainBlendAtlas.SAND_ART.get_image().get_pixel(0, 0)
	for y in range(SIZE):
		for x in range(SIZE):
			# Quiet, warm tonal clusters instead of an eight-pixel spot repeat.
			var tone = floori(broad.get_pixel(x, y).r * 4.0) - 2
			image.set_pixel(x, y, sand_paint + Color(tone * 2.0, tone * 1.5, tone) / 255.0)
	var rng = RandomNumberGenerator.new()
	rng.seed = 771932
	for y in range(0, SIZE, 16):
		for x in range(0, SIZE, 16):
			var anchor = Vector2i(x + rng.randi_range(0, 15), y + rng.randi_range(0, 15))
			var choice = rng.randf()
			if choice < 0.42:
				var tint = Color(6, 5, 4) / 255.0 if choice < 0.19 else -Color(7, 6, 4) / 255.0
				_mark(image, anchor, tint)
				if rng.randf() < 0.23:
					_mark(image, anchor + Vector2i.RIGHT, tint * 0.65)
	# Sparse, broken ripple shoulders. Jitter, taper and bends keep them from
	# reading as rows. Their contrast stays below that of the isolated grains.
	for y in range(0, SIZE, 24):
		for x in range(0, SIZE, 32):
			if rng.randf() > 0.38:
				continue
			var anchor = Vector2i(x + rng.randi_range(0, 20), y + rng.randi_range(0, 20))
			var length = rng.randi_range(7, 17)
			var bend = rng.randi_range(-2, 2)
			var nick = rng.randi_range(2, length - 3)
			for step in range(length):
				if step == nick or step == nick + 1:
					continue
				var row = roundi(sin(float(step) / length * PI) * bend)
				var point = anchor + Vector2i(step, row)
				_mark(image, point, Color(3, 3, 2) / 255.0)
				if step > 1 and step < length - 2:
					_mark(image, point + Vector2i.DOWN, -Color(3, 3, 2) / 255.0)
	_texture = ImageTexture.create_from_image(image)
	return _texture

static func _mark(image: Image, point: Vector2i, tint: Color) -> void:
	point = Vector2i(posmod(point.x, SIZE), posmod(point.y, SIZE))
	image.set_pixelv(point, image.get_pixelv(point) + tint)
