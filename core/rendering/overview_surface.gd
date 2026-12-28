class_name OverviewSurface
extends RefCounted

# Reuse readonly, authored terrain samples across overview bounds and scales.
# Each cached chunk includes its 9 dependency identities/revisions and the
# active atlas identity. Two readonly RGBA buffers cost 32 KiB; total residency is bounded.
static var _cache = GenerationCache.new(16 * 1024 * 1024, func(value): return value[0].size() + value[1].size())
var chunks: Dictionary
var visuals: TileVisuals
var terrain_ink: Image
var terrain_mask: Image
var finite_size: int

func _init(source: Dictionary, catalog: TileVisuals, ink: Image, mask: Image, size: int = 0) -> void:
	chunks = source
	visuals = catalog
	terrain_ink = ink
	terrain_mask = mask
	finite_size = size

func build(bounds: Rect2i, stride: int, cancelled: Callable) -> Array[Image]:
	var samples_per_cell = 2 / stride
	var size = bounds.size * samples_per_cell
	var surface = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	var mask = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	var area = WorldTypes.chunk_footprint(bounds)
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			if cancelled.call(): return [surface,mask]
			var coords = Vector2i(x,y)
			if ChunkInterest.HALO.all(func(offset): return not chunks.has(coords+offset)): continue
			var key = OverviewLandscape.chunk_key(chunks,coords,0)
			var pixels: Array[PackedByteArray]
			if key.is_empty(): pixels = _chunk_pixels(coords)
			else: pixels.assign(_cache.get_or_build(key+":"+str(terrain_ink.get_instance_id())+":"+str(finite_size),func(): return _chunk_pixels(coords)))
			var overlap = Rect2i(coords*32,Vector2i.ONE*32).intersection(bounds)
			for channel in range(2):
				var image = Image.create_from_data(64,64,false,Image.FORMAT_RGBA8,pixels[channel])
				if stride == 2:
					image.resize(32,32,Image.INTERPOLATE_BILINEAR)
				var rect = Rect2i((overlap.position-coords*32)*samples_per_cell,overlap.size*samples_per_cell)
				var target = (overlap.position-bounds.position)*samples_per_cell
				(surface if channel == 0 else mask).blit_rect(image,rect,target)
	return [surface,mask]

func _chunk_pixels(coords: Vector2i) -> Array[PackedByteArray]:
	var pixels: Array[PackedByteArray] = []
	pixels.assign(ChunkMeshBuffer.overview_surface(chunks, coords, finite_size, visuals._terrain_materials,
		visuals._terrain_blend_lookup, terrain_ink, terrain_mask, visuals.water_color, IslandGround.PALETTE[0]))
	return pixels
