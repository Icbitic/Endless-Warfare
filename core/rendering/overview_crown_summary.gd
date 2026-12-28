class_name OverviewCrownSummary
extends RefCounted

# A bounded coarse label map, not a second scene or full native tree lookup.
# Templates are baked from authored crown ink; map workers only compose them.
# Match the overview shader's normalized sun and minimum solar elevation.
# Crown labels already contain camera-height displacement, which is undone
# when casting onto the ground. Pad labels only; terrain sampling stays fixed.
static func shadow_margin(heights_native: PackedFloat32Array, stride: int) -> int:
	if heights_native.is_empty(): return 0
	var highest = 0.0
	for height in heights_native: highest = maxf(highest,height)
	var height_cells = highest*LightloomTreeGeometry.DISPLAY_SCALE/WorldTypes.CELL_SIZE
	var slope_bound = maxf(1.0,1.0/FoliageChunkBuilder.GROUND_SCALE)/0.18
	var reach = height_cells*(slope_bound+cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)))
	return ceili((reach+1.0)/stride)*stride

static func root_margin(crowns: Array, stride: int) -> int:
	var reach = 16
	for crown: Dictionary in crowns:
		var template: Dictionary = crown.templates[stride]
		var first: Vector2i = template.offset
		var last: Vector2i = first+template.size
		var pixels = maxi(maxi(absi(first.x),absi(first.y)),maxi(absi(last.x),absi(last.y)))
		reach = maxi(reach,ceili(float(pixels)*stride/2.0)+1)
	return reach

static func build(bounds: Rect2i, stride: int, roots: Dictionary, preset: Dictionary, seed_value: int,
		indices: Dictionary, crowns: Array, cancelled: Callable) -> Image:
	assert(stride in [1,2] and posmod(bounds.position.x,stride) == 0 and posmod(bounds.position.y,stride) == 0)
	var samples_per_cell = 2/stride
	var size = bounds.size*samples_per_cell
	var result = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	var sorted = roots.keys()
	sorted.sort_custom(func(a,b):
		if a.y != b.y: return a.y < b.y
		return MeshObjectBuilder.depth_order(a,seed_value) < MeshObjectBuilder.depth_order(b,seed_value))
	var images = {}
	for root: Vector2i in sorted:
		if cancelled.call(): return result
		var family: Dictionary = roots[root] if roots[root] is Dictionary else preset
		var variant = MeshObjectBuilder.variant_for(family,root,seed_value)
		assert(family.presentation_scale == Vector3.ONE * LightloomTreeGeometry.DISPLAY_SCALE and variant.scale == Vector2.ONE,"Distant crowns use authored native sprite scale")
		var index: int = indices[variant.art]
		var key = index
		var template: Dictionary = crowns[index].templates[stride]
		if not images.has(key): images[key] = Image.create_from_data(template.size.x,template.size.y,false,Image.FORMAT_RGBA8,template.pixels)
		var stamp: Image = images[key]
		var top = (root-bounds.position)*samples_per_cell+template.offset
		result.blit_rect_mask(stamp,stamp,Rect2i(Vector2i.ZERO,stamp.get_size()),top)
	return result
