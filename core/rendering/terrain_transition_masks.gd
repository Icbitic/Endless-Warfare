class_name TerrainTransitionMasks
extends RefCounted

# One asset-authored border family, independent of the materials using it.
# Tags: 0 backing, 1 fill, 2+ painted accents. Native variants retain their
# order and weight; categorical coverage shares duplicate fill masks.
const CORNER_BITS = [0, 2, 6, 8]
var side: int
var palette = PackedColorArray()
var tags: Array = []
var regions: Array = []
var coverage: Array = []

static func from_atlas(atlas: Image, source: TileSetAtlasSource, backing: Color, fill: Color) -> TerrainTransitionMasks:
	var family = TerrainTransitionMasks.new()
	family.side = source.texture_region_size.x
	assert(family.side >= 2 and family.side % 2 == 0 and source.texture_region_size.y == family.side)
	var size = family.side
	var half = size / 2
	family.palette.append_array(PackedColorArray([backing, fill]))
	var variants: Dictionary = source.get_meta("variants")
	for corners in range(16):
		var key = 0
		for bit in range(4):
			if corners & (1 << bit):
				key |= 1 << CORNER_BITS[bit]
		var masks: Array[PackedByteArray] = []
		var rects: Array[Rect2] = []
		for coordinate in variants.get(key, []):
			var rect = Rect2(source.get_tile_texture_region(coordinate))
			var mask = PackedByteArray()
			mask.resize(size * size)
			for y in range(size):
				for x in range(size):
					var color = atlas.get_pixelv(Vector2i(rect.position) + Vector2i(x, y))
					var tag = family.palette.find(color)
					if tag < 0:
						tag = family.palette.size()
						family.palette.append(color)
					mask[y * size + x] = tag
			masks.append(mask)
			rects.append(rect)
		family.tags.append(masks)
		family.regions.append(rects)
	var empty = PackedByteArray()
	empty.resize(size * size)
	family.tags[0] = [empty]
	# Missing diagonal drawings are assembled from the painted corner quarters.
	for corners in [6, 9]:
		if not family.tags[corners].is_empty():
			continue
		var first = 1 if corners == 6 else 0
		var second = 2 if corners == 6 else 3
		for a in family.tags[1 << first]:
			for b in family.tags[1 << second]:
				var mask = empty.duplicate()
				for part in [[first, a], [second, b]]:
					var origin = Vector2i((part[0] % 2) * half, (part[0] / 2) * half)
					for y in range(origin.y, origin.y + half):
						for x in range(origin.x, origin.x + half):
							mask[y * size + x] = part[1][y * size + x]
				family.tags[corners].append(mask)
	for masks in family.tags:
		var fills: Array[PackedByteArray] = []
		for tags_in_tile in masks:
			var mask = PackedByteArray()
			mask.resize(size * size)
			for pixel in range(size * size):
				# Painted soil accents belong to the fill, rather than exposing
				# backing-colour holes when this border is used for sand.
				mask[pixel] = int(tags_in_tile[pixel] != 0)
			mask = family._without_flecks(mask)
			if mask not in fills:
				fills.append(mask)
		family.coverage.append(fills)
	return family

# The atlas has small ridges along mud edges. On long, low-contrast meadow
# borders those ridges form dotted lines. Use longer native pixel runs there.
# Keep turns, diagonal corners, shore and floor masks exactly as drawn.
const FIELD_RUNS = [
	[10,10,11,11,12,12,12,12,12,12,12,11,11,11,10,10],
	[11,11,11,11,11,10,10,10,9,9,8,8,9,9,10,10],
	[10,10,9,9,9,9,9,9,9,9,10,10,10,10,10,10],
	[10,10,10,10,9,9,9,9,10,10,11,11,11,11,11,11]]

func for_ground() -> TerrainTransitionMasks:
	if side != FIELD_RUNS[0].size(): return self
	var family = TerrainTransitionMasks.new()
	family.side = side
	family.tags = tags
	family.palette = palette
	family.regions = regions
	family.coverage = coverage.duplicate()
	for corners in [3,5,10,12]:
		var vertical = corners == 5 or corners == 10
		var reverse = corners == 10 or corners == 12
		var masks: Array[PackedByteArray] = []
		for variant in FIELD_RUNS.size() * 2:
			var run = FIELD_RUNS[variant % FIELD_RUNS.size()]
			var mask = PackedByteArray()
			mask.resize(side * side)
			var flip = reverse != (variant >= FIELD_RUNS.size())
			for along in side:
				var depth = run[side - along - 1 if flip else along]
				for pixel in depth:
					var across = side - pixel - 1 if reverse else pixel
					mask[along * side + across if vertical else across * side + along] = 1
			masks.append(mask)
		family.coverage[corners] = masks
	return family

func paint(corners: int, variant: int, texture: Image, colors: PackedColorArray) -> Image:
	var image = Image.create(side, side, false, Image.FORMAT_RGBA8)
	var mask: PackedByteArray = tags[corners][variant % tags[corners].size()]
	for y in range(side):
		for x in range(side):
			var tag = mask[y * side + x]
			image.set_pixel(x, y, texture.get_pixel(x, y) if tag == 1 else colors[tag])
	return image

func compose(materials: Array, layers: Array[int], backing: int, variant: int) -> PackedByteArray:
	var result = PackedByteArray()
	result.resize(side * side)
	result.fill(backing)
	for material in layers:
		var corners = 0
		for bit in range(4):
			corners |= int(materials[bit] == material) << bit
		if corners == 0:
			continue
		var mask: PackedByteArray = coverage[corners][variant % coverage[corners].size()]
		for pixel in range(side * side):
			if mask[pixel] != 0:
				result[pixel] = material
	# Layer intersections can cut off an otherwise connected border pixel.
	# Keep each material attached to a corner after the final composition.
	return _without_flecks(result)

func _without_flecks(pixels: PackedByteArray) -> PackedByteArray:
	var connected = PackedByteArray()
	connected.resize(side * side)
	var area = side * side
	var queue: Array[int] = [0, side - 1, area - side, area - 1]
	for pixel in queue:
		connected[pixel] = 1
	var head = 0
	while head < queue.size():
		var pixel = queue[head]
		head += 1
		for next in [pixel - side, pixel + side, pixel - 1, pixel + 1]:
			if next < 0 or next >= area or (absi(next - pixel) != side and next / side != pixel / side):
				continue
			if not connected[next] and pixels[next] == pixels[pixel]:
				connected[next] = 1
				queue.append(next)
	if queue.size() == area:
		return pixels
	# Grow the connected ground through isolated flecks and enclosed holes.
	# This changes only disconnected decoration; painted edge jitter survives.
	var result = pixels.duplicate()
	head = 0
	while head < queue.size():
		var pixel = queue[head]
		head += 1
		for next in [pixel - side, pixel + side, pixel - 1, pixel + 1]:
			if next < 0 or next >= area or (absi(next - pixel) != side and next / side != pixel / side):
				continue
			if not connected[next]:
				connected[next] = 1
				result[next] = result[pixel]
				queue.append(next)
	return result
