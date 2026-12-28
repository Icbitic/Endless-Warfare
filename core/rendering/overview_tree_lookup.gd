class_name OverviewTreeLookup
extends RefCounted

# The source ink is shared by every sun angle. Upload its palette index once
# per pixel instead of an RGBA atlas address. Index zero is bare ground.
var palette = PackedColorArray([Color.TRANSPARENT])
var _stamps: Array[Image] = []
var _masks: Array[Image] = []
var _format = Image.FORMAT_RG8

func _init(artwork: Array[Image]) -> void:
	var indices = {}
	for art in artwork:
		var pixels = PackedByteArray()
		pixels.resize(art.get_width()*art.get_height()*2)
		for y in range(art.get_height()):
			for x in range(art.get_width()):
				var ink = art.get_pixel(x,y)
				if ink.a < 0.5: continue
				if not indices.has(ink):
					indices[ink] = palette.size()
					palette.append(ink)
				pixels.encode_u16((y*art.get_width()+x)*2,indices[ink])
		_masks.append(art)
		_stamps.append(Image.create_from_data(art.get_width(),art.get_height(),false,_format,pixels))
	# A second channel also supports artwork with more than 255 colours.
	if palette.size() <= 256:
		_format = Image.FORMAT_R8
		for stamp in _stamps: stamp.convert(_format)

func build(bounds: Rect2i, roots: Dictionary, preset: Dictionary, seed_value: int, indices: Dictionary,
		anchors: Array[Vector2i], cancelled: Callable) -> Image:
	var result = Image.create(bounds.size.x*8,bounds.size.y*8,false,_format)
	var scaled_stamps = {}
	var sorted = roots.keys()
	sorted.sort_custom(func(a,b):
		if a.y != b.y: return a.y < b.y
		return MeshObjectBuilder.depth_order(a,seed_value) < MeshObjectBuilder.depth_order(b,seed_value))
	for root: Vector2i in sorted:
		if cancelled.call(): return result
		var family: Dictionary = roots[root] if roots[root] is Dictionary else preset
		var variant = MeshObjectBuilder.variant_for(family,root,seed_value)
		var index: int = indices[variant.art]
		var scale_value: float = family.presentation_scale.x*variant.scale.x
		var top = Vector2((root-bounds.position)*8)+family.anchor-Vector2(anchors[index])*scale_value
		var stamp = _stamps[index]
		var mask = _masks[index]
		if not is_equal_approx(scale_value,1.0):
			if not scaled_stamps.has(index):
				var pair = [stamp.duplicate(),mask.duplicate()]
				for image: Image in pair:
					image.resize(roundi(stamp.get_width()*scale_value),roundi(stamp.get_height()*scale_value),Image.INTERPOLATE_NEAREST)
				scaled_stamps[index] = pair
			stamp = scaled_stamps[index][0]
			mask = scaled_stamps[index][1]
		result.blit_rect_mask(stamp,mask,Rect2i(Vector2i.ZERO,stamp.get_size()),Vector2i(top.round()))
	return result
