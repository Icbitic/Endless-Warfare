extends SceneTree

const CrownLod = preload("res://tools/art/crown_lod.gd")
var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_CROWN: "+message)

func _initialize() -> void:
	_voting()
	_shadow_heights()
	_handoff_coverage()
	var library = MeshObjectLibrary.new()
	check(library.crown_shadows.is_read_only(),"shared shadow-height metadata is immutable")
	var crowns = []
	var indices = {}
	for entry in library.lightloom_entries:
		indices[entry.bundle.id] = crowns.size()
		crowns.append(entry.overview_crowns)
	_offscreen_roots(library,crowns,indices)
	var addresses = 0
	for index in range(library.lightloom_entries.size()):
		var entry: Dictionary = library.lightloom_entries[index]
		var art = LightloomTreeGeometry.image(entry.bundle.manifest.art)
		var root = Vector2i(entry.bundle.manifest.root[0],entry.bundle.manifest.root[1])
		var height_sum = 0.0
		var count = 0
		for pixel in range(entry.bundle.geometry.receiver_material.size()):
			if int(entry.bundle.geometry.receiver_material[pixel]) != 1: continue
			height_sum += entry.bundle.geometry.receiver_heights[pixel]
			count += 1
		check(absf(entry.overview_crowns.mean_height_native-height_sum/count) < .00001,
			"each height comes from this exact sprite's crown receivers")
		check(entry.overview_crowns.crown_pixels == count,"height weights count actual crown ink")
		var group = int(library.crown_shadows.groups[index])
		check(group >= 0 and group < library.crown_shadows.count,"every source has a bounded shadow group")
		var approximation: float = library.crown_shadows.heights_native[group]
		check(absf(approximation/(height_sum/count)-1.0) <= CrownLod.SHADOW_RELATIVE_ERROR+.000001,
			"coarse height remains within the declared bound for every source")
		var preset = {"anchor":Vector2(4,8),"presentation_scale":Vector3.ONE*LightloomTreeGeometry.DISPLAY_SCALE,
			"distribution":PackedFloat32Array([1.0]),"variants":[{"art":entry.bundle.id,"scale":Vector2.ONE}]}
		for stride in [1,2]:
			var bounds = Rect2i(-16,-16,32,32)
			var tree = Vector2i(1,-1)
			var image = OverviewCrownSummary.build(bounds,stride,{tree:true},preset,99,indices,crowns,func(): return false)
			var distant = Vector2i(640000000,-640000000)
			var far = OverviewCrownSummary.build(Rect2i(bounds.position+distant,bounds.size),stride,{tree+distant:true},preset,99,indices,crowns,func(): return false)
			check(image.get_data() == far.get_data(),"signed distant roots retain identical coarse addresses")
			check(image.get_size() == bounds.size*(2/stride),"summary allocation stays at one or two samples per cell")
			var step_pixels = WorldTypes.CELL_PIXELS*stride/2
			var native_top = (tree-bounds.position)*WorldTypes.CELL_PIXELS+Vector2i(preset.anchor*WorldTypes.PIXELS_PER_UNIT)-root
			for y in range(image.get_height()):
				for x in range(image.get_width()):
					var label = image.get_pixel(x,y)
					if label.a < 0.5: continue
					var source = Vector2i(roundi(label.r*255.0),roundi(label.g*255.0))
					check(roundi(label.b*255.0) == index,"each label refers to its actual authored species")
					check(Rect2i(Vector2i.ZERO,art.get_size()).has_point(source),"rectangular source address lies inside native art")
					check(art.get_pixelv(source).a > 0.5 and int(entry.bundle.geometry.receiver_material[source.y*art.get_width()+source.x]) == 1,"only real opaque crown ink supplies distant pigment")
					check(Rect2i(Vector2i(x,y)*step_pixels,Vector2i.ONE*step_pixels).has_point(native_top+source),"source address belongs to the exact corresponding world-grid block")
					addresses += 1
		var cancelled = OverviewCrownSummary.build(Rect2i(-16,-16,32,32),1,{Vector2i.ZERO:true},preset,99,indices,crowns,func(): return true)
		check(cancelled.is_invisible(),"cancelled summary publishes no crown ink")
	check(LandscapeTransition.crown_weight(3.0,500.0) == 1.0 and LandscapeTransition.crown_weight(3.0,1200.0) == 0.0,"summary finishes before larger map sampling takes over")
	print("OVERVIEW_CROWN_RESULT: ","PASS" if failures == 0 else "FAIL","; source addresses=",addresses)
	quit(int(failures > 0))

func _handoff_coverage() -> void:
	# A readable regional crown must not disappear into a flat stand and then
	# reappear as the camera zooms out. Test the full transition at different
	# viewport sizes, independent of its chosen interpolation curve.
	for viewport_width in [640.0,960.0,1280.0,1600.0]:
		for width in [200.0,240.0,260.0,280.0,300.0,320.0,340.0,500.0]:
			var pixels = viewport_width/width
			var individual = LandscapeTransition.tree_weight(pixels,width)
			var summary = LandscapeTransition.crown_weight(pixels,width)
			var coverage = individual+(1.0-individual)*summary
			check(is_equal_approx(coverage,1.0),"readable crowns retain full coverage at viewport %s, width %s" % [viewport_width,width])

func _voting() -> void:
	var side = WorldTypes.CELL_PIXELS
	var half = side/2
	var art = Image.create(side,side,false,Image.FORMAT_RGBA8)
	var materials: Array = []
	materials.resize(side*side)
	materials.fill(0)
	var light = Color("75a650")
	var dark = Color("2e663a")
	for y in range(side):
		for x in range(side):
			var colour = light if x < half - 1 else dark
			if y >= half: colour = Color("79513c") if x < half else dark
			art.set_pixel(x,y,colour)
			materials[y*side+x] = 1 if y < half and x < half or y >= half and x >= half else 2
	var used = {}
	var data = CrownLod._template(art,materials,7,Vector2i.ZERO,1,used)
	var image = Image.create_from_data(data.size.x,data.size.y,false,Image.FORMAT_RGBA8,data.pixels)
	var first = image.get_pixel(0,0)
	check(art.get_pixel(roundi(first.r*255),roundi(first.g*255)) == light,"majority reference ink wins over a minority accent")
	check(image.get_pixel(1,0).a == 0.0 and image.get_pixel(0,1).a == 0.0,"trunk-only blocks never become canopy pixels")
	check(roundi(first.b*255) == 7 and first.a == 1.0,"voting preserves the source key and opaque coverage")

func _shadow_heights() -> void:
	var atlas = []
	atlas.resize(256)
	atlas.fill({"mean_height_native":16.0,"crown_pixels":1})
	atlas[255] = {"mean_height_native":48.0,"crown_pixels":1}
	var all_sources = CrownLod.shadow_plan(atlas)
	check(all_sources.groups[255] == 1 and all_sources.count == 2, "the full source byte addresses the same bounded shadow plan")
	var plan = CrownLod.shadow_plan([
		{"mean_height_native":16.0,"crown_pixels":1},
		{"mean_height_native":18.0,"crown_pixels":3},
		{"mean_height_native":64.0,"crown_pixels":2}])
	check(plan.count == 2 and plan.heights_native.size() == 6 and plan.groups.size() == CrownLod.SHADOW_ENTRY_LIMIT,
		"height grouping keeps a fixed, small shader budget")
	check(absf(plan.heights_native[0]-17.5) < .00001 and plan.heights_native[1] == 64.0,
		"crown area supplies the representative physical height")
	check(plan.groups[0] == 0 and plan.groups[1] == 0 and plan.groups[2] == 1,
		"group assignments retain source identity")
	var bounded = CrownLod.shadow_plan([
		{"mean_height_native":16.0,"crown_pixels":99},
		{"mean_height_native":21.0,"crown_pixels":1}])
	check(bounded.count == 1 and absf(bounded.heights_native[0]-17.85) < .00001,
		"a common short tree cannot force a rare taller source outside its height bound")

func _offscreen_roots(library: MeshObjectLibrary, crowns: Array, indices: Dictionary) -> void:
	var job = OverviewMapJob.new()
	job.bounds = Rect2i(0,0,64,64)
	job.stride = 1
	job.seed_value = 99
	job.climate = true
	job.climate_seed = 99
	job.climate_offset = WorldGeography.cell_at(0,8)
	job.individual_trees = false
	job.crowns_requested = true
	job.crown_shadow_heights = library.crown_shadows.heights_native
	job.crown_stamps = crowns
	job.tree_indices = indices
	job.tree_preset = library.presets["woodland:tree"]
	job.tree_families = library.presets
	job.chunks = {}
	for y in range(2):
		for x in range(3):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			if x == 2 and y == 0: chunk.objects[Vector3i(2,16,WorldTypes.Layer.PLANT)] = WorldTypes.Tile.TREE
			job.chunks[Vector2i(x,y)] = {"terrain":chunk.terrain,"objects":chunk.objects,"water_bodies":chunk.water_bodies}
	job.build()
	check(job.image.get_size() == Vector2i(64,64) and job.tree_lookup.get_size() == Vector2i.ONE,
		"offscreen casters enlarge neither terrain fields nor native lookup")
	check(not job.crown_summary.is_invisible(),"a tree rooted beyond the view contributes a shadow caster")
	var transform = job.crown_summary_uv
	check(absf(job.crown_summary.get_width()*transform.x-128.0) < .001,
		"padded labels preserve two samples per world cell")
	var margin = OverviewCrownSummary.shadow_margin(job.crown_shadow_heights,1)
	for elevation in [0.0,5.0,15.0,45.0,90.0]:
		for azimuth in range(0,360,15):
			var e = deg_to_rad(elevation)
			var a = deg_to_rad(float(azimuth))
			var sun = Vector3(cos(e)*cos(a),sin(e),cos(e)*sin(a))
			var displacement = (Vector2(sun.x,sun.z/FoliageChunkBuilder.GROUND_SCALE)/maxf(sun.y,.18)-Vector2(0,cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))))*float(Array(job.crown_shadow_heights).max())/WorldTypes.CELL_PIXELS
			check(maxf(absf(displacement.x),absf(displacement.y)) < margin,
				"crown padding covers all solar directions including the horizon")
	job.crowns_requested = false
	job.build()
	check(job.crown_summary.get_size() == Vector2i.ONE,"close views allocate no unused offscreen crown map")

	# Keep this coastline fixed when a different island gets the first
	# settlement. We need trees in reach of the south edge of the survey.
	var snapshot = IslandFixture.survey().world
	var recipe = {"bounds":Rect2i(0,0,snapshot.map_size,snapshot.map_size)}
	var source = {"chunks":{}}
	for coords in snapshot.chunks:
		var c = snapshot.chunks[coords]
		source.chunks[coords] = {"terrain":c.terrain,"objects":c.objects,"water_bodies":c.water_bodies}
	# Fix the requested reach for this procedural-discovery fixture. The
	# catalogue's tallest crown can change with art, but this case must still
	# include an island outside the normal terrain field. Actual source-height
	# bounds and all solar directions are checked above with the live catalogue.
	job.crown_shadow_heights = PackedFloat32Array([16.0 * WorldTypes.CELL_PIXELS])
	margin = OverviewCrownSummary.shadow_margin(job.crown_shadow_heights,1)
	var lowest = Vector2i(0,-2147483647)
	for coords: Vector2i in source.chunks:
		for local: Vector3i in source.chunks[coords].objects:
			if source.chunks[coords].objects[local] != WorldTypes.Tile.TREE: continue
			var point: Vector2i = recipe.bounds.position+coords*32+Vector2i(local.x,local.y)
			if point.y > lowest.y: lowest = point
	check(lowest.y > recipe.bounds.end.y-margin,"fixture has a crown in offscreen shadow reach")
	job.bounds = Rect2i(lowest.x-32,recipe.bounds.end.y,64,64)
	job.chunks = source.chunks
	job.crowns_requested = true
	job.climate_offset = Vector2i.ZERO
	job.build()
	check(not job.bounds.intersects(recipe.bounds),"fixture island lies outside terrain sampling")
	check(not job.crown_summary.is_invisible(),"offscreen procedural islands supply real crown labels")
	var roots = {}
	var padded = job.bounds.grow(margin)
	job._collect_roots(source.chunks,recipe.bounds.position,roots,padded.grow(OverviewCrownSummary.root_margin(crowns,1)),recipe.get("habitat_origin",recipe.bounds.position))
	var expected = OverviewCrownSummary.build(padded,1,roots,job.tree_preset,99,indices,crowns,func(): return false)
	var compared = 0
	for y in range(expected.get_height()):
		for x in range(expected.get_width()):
			var pixel = expected.get_pixel(x,y)
			if pixel.a < .5: continue
			compared += 1
			check(pixel == job.crown_summary.get_pixel(x,y),"procedural halo matches the authoritative island crowns")
	check(compared > 0,"procedural comparison contains actual authored crown samples")
