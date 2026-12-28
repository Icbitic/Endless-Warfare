extends RefCounted

const SHADOW_GROUP_LIMIT = 6
# The overview stores the source drawing in one byte. All 256 possible
# indices share the same six shadow samples, independent of catalogue size.
const SHADOW_ENTRY_LIMIT = 256
const SHADOW_RELATIVE_ERROR = 0.15

# Bake light-independent source addresses for distant crown summaries. One
# output sample represents four or eight native pixels; no source PNG
# is resized. Voting uses reference ink, so a moving sun cannot change labels.
static func addresses(bundle: Dictionary, index: int, anchor: Vector2) -> Dictionary:
	var art: Image = bundle.material.get_shader_parameter("tree_art").get_image()
	var root = Vector2i(bundle.manifest.root[0],bundle.manifest.root[1])
	var templates = {}
	var used = {}
	for stride in [1,2]:
		templates[stride] = _template(art,bundle.geometry.receiver_material,index,Vector2i(anchor * WorldTypes.PIXELS_PER_UNIT)-root,stride,used)
	var pixels = PackedVector2Array()
	for point: Vector2i in used: pixels.append(point)
	var height_sum = 0.0
	var crown_pixels = 0
	for pixel in range(bundle.geometry.receiver_material.size()):
		if int(bundle.geometry.receiver_material[pixel]) != 1: continue
		height_sum += float(bundle.geometry.receiver_heights[pixel])
		crown_pixels += 1
	assert(crown_pixels > 0)
	return {"templates":templates,"source_pixels":pixels,
		"mean_height_native":height_sum/crown_pixels,"crown_pixels":crown_pixels}

static func shadow_plan(crowns: Array) -> Dictionary:
	# A small, stable set of heights follows authored receivers, never the
	# current view's root mix. Each source stays within the relative error
	# bound; canopy area weights the representative height inside that bound.
	assert(not crowns.is_empty() and crowns.size() <= SHADOW_ENTRY_LIMIT)
	var ordered = []
	for index in range(crowns.size()):
		var height = float(crowns[index].mean_height_native)
		var weight = int(crowns[index].crown_pixels)
		assert(is_finite(height) and height > 0.0 and weight > 0)
		ordered.append({"index":index,"height":height,"weight":weight})
	ordered.sort_custom(func(a,b):
		if a.height != b.height: return a.height < b.height
		return a.index < b.index)
	var heights = PackedFloat32Array()
	heights.resize(SHADOW_GROUP_LIMIT)
	var assignments = PackedFloat32Array()
	assignments.resize(SHADOW_ENTRY_LIMIT)
	assignments.fill(-1.0)
	var first = 0
	var count = 0
	while first < ordered.size():
		assert(count < SHADOW_GROUP_LIMIT,"Tree heights exceed the bounded overview shadow groups")
		var last = first
		var low = 0.0
		var high = INF
		var weighted = 0.0
		var weight = 0
		while last < ordered.size():
			var sample: Dictionary = ordered[last]
			var next_low = maxf(low,sample.height*(1.0-SHADOW_RELATIVE_ERROR))
			var next_high = minf(high,sample.height*(1.0+SHADOW_RELATIVE_ERROR))
			if next_low > next_high: break
			low = next_low
			high = next_high
			weighted += sample.height*sample.weight
			weight += sample.weight
			last += 1
		heights[count] = clampf(weighted/weight,low,high)
		for index in range(first,last): assignments[ordered[index].index] = count
		first = last
		count += 1
	return {"count":count,"heights_native":heights,"groups":assignments,
		"relative_error":SHADOW_RELATIVE_ERROR}

static func _template(art: Image, materials: Array, index: int, offset: Vector2i,
		stride: int, used: Dictionary) -> Dictionary:
	var step_pixels = WorldTypes.CELL_PIXELS*stride/2
	var top = offset
	var first = Vector2i(WorldTypes.floor_div(top.x,step_pixels),WorldTypes.floor_div(top.y,step_pixels))
	var last = Vector2i(ceili(float(top.x+art.get_width())/step_pixels),ceili(float(top.y+art.get_height())/step_pixels))
	var size = last-first
	var data = PackedByteArray()
	data.resize(size.x*size.y*4)
	for by in range(size.y):
		for bx in range(size.x):
			var native_first = (first+Vector2i(bx,by))*step_pixels-top
			var center = Vector2(native_first)+Vector2.ONE*step_pixels*0.5
			var votes = {}
			var count = 0
			for y in range(maxi(0,native_first.y),mini(art.get_height(),native_first.y+step_pixels)):
				for x in range(maxi(0,native_first.x),mini(art.get_width(),native_first.x+step_pixels)):
					if int(materials[y*art.get_width()+x]) != 1: continue
					var colour = art.get_pixel(x,y)
					if colour.a < 0.5: continue
					# Nearby source pigments vote together; the winning address is
					# still one actual authored pixel, never a synthesized colour.
					var key = roundi(colour.r*31.0)*1024+roundi(colour.g*31.0)*32+roundi(colour.b*31.0)
					var distance = (Vector2(x,y)+Vector2.ONE*0.5).distance_squared_to(center)
					var vote: Dictionary = votes.get(key,{"count":0,"distance":INF,"point":Vector2i.ZERO})
					vote.count += 1
					if distance < vote.distance:
						vote.distance = distance
						vote.point = Vector2i(x,y)
					votes[key] = vote
					count += 1
			if count < step_pixels*step_pixels*0.20: continue
			var best = -1
			var point = Vector2i.ZERO
			for vote: Dictionary in votes.values():
				if vote.count > best:
					best = vote.count
					point = vote.point
			var target = (by*size.x+bx)*4
			data[target] = point.x
			data[target+1] = point.y
			data[target+2] = index
			data[target+3] = 255
			used[point] = true
	return {"offset":first,"size":size,"pixels":data}
