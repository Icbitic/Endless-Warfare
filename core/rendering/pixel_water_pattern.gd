class_name PixelWaterPattern
extends RefCounted

# Original pixel drawings, compiled once and shared. R: submerged mottles,
# G: broken ripple strokes, B: each stroke's phase. Native texels never blur.
const SIZE = 256
static var _texture: Texture2D

static func texture() -> Texture2D:
	if _texture:
		return _texture
	var image = Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var rng = RandomNumberGenerator.new()
	rng.seed = 42971
	for row in range(22):
		for column in range(18):
			if rng.randf() < 0.17:
				continue
			var center = Vector2i(column * 14 + rng.randi_range(-5, 5) + (row % 2) * 6, row * 12 + rng.randi_range(-4, 4))
			var radius = Vector2i(rng.randi_range(2, 5), rng.randi_range(1, 3))
			var lean = rng.randi_range(-1, 1)
			for y in range(-radius.y, radius.y + 1):
				for x in range(-radius.x, radius.x + 1):
					var shape = pow(float(x - lean * y) / (radius.x + 0.5), 2.0) + pow(float(y) / (radius.y + 0.5), 2.0)
					if shape > 1.0 or (x == radius.x and y == radius.y):
						continue
					var point = _wrapped(center + Vector2i(x, y))
					image.set_pixelv(point, Color(0.30 if shape > 0.52 else (0.56 if y < 0 else 0.72), 0, 0, 0))
	for index in range(220):
		var start = Vector2i(rng.randi_range(0, SIZE - 1), rng.randi_range(0, SIZE - 1))
		var length = rng.randi_range(4, 11)
		var bend = rng.randi_range(0, 2)
		var phase = rng.randf()
		for x in range(length):
			if x == length - 2 and index % 3 == 0:
				continue
			var y = (1 if x < 2 or x > length - 3 else 0) * bend
			var point = _wrapped(start + Vector2i(x, y))
			var pixel = image.get_pixelv(point)
			pixel.g = 0.55 if x == 0 or x == length - 1 else 1.0
			pixel.b = phase
			image.set_pixelv(point, pixel)
	_texture = ImageTexture.create_from_image(image)
	return _texture

static func _wrapped(point: Vector2i) -> Vector2i:
	return Vector2i(posmod(point.x, SIZE), posmod(point.y, SIZE))
