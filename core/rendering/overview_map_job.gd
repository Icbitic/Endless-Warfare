class_name OverviewMapJob
extends RefCounted

const TREE_MARGIN = 16
const CHART_STRIDE = 16
const Archive = preload("res://core/rendering/chart_archive.gd")
const WORLD_STEP = 256
const BAND_STRIDE = Archive.LAST
const BAND_SIZE = Vector2i(WorldGeography.CIRCUMFERENCE,WorldGeography.HALF_HEIGHT * 2) / BAND_STRIDE
# Keep a whole world's small chart levels without evicting a visited coast
# every time the player zooms out. No simulation chunks are needed for either.
const ATLAS_STRIDE = Archive.FIRST
static var chart_cache = GenerationCache.new(52 * 1024 * 1024, GenerationCache.packed_bytes)
static var coast_cache = GenerationCache.new(24 * 1024 * 1024, GenerationCache.packed_bytes)

var bounds: Rect2i
var stride: int
var seed_value: int
var profile: TerrainGenerationProfile
var procedural: bool
var climate = false
var climate_offset = Vector2i.ZERO
var climate_seed: int
var finite_size = 0
var island_survey = PackedFloat32Array()
var chunks: Dictionary
var map_records = PackedInt32Array()
var revision: int
var epoch: int
var task_id: int
var image: Image
var structures: Image
var tree_lookup: Image
var tree_grid = Vector4(1,1,0,0)
var crown_summary: Image
var crown_summary_uv = Vector4(1,1,0,0)
var crowns_requested = false
var crown_shadow_heights = PackedFloat32Array()
var ground_pigments: Image
var ground_normals: Image
var surface: Image
var surface_mask: Image
var surface_uv = Vector4(1,1,0,0)
var architecture: Image
var roof_coverage: Image
var architecture_uv = Vector4(1,1,0,0)
var visuals: TileVisuals
var terrain_ink: Image
var terrain_mask: Image
var tree_roots: Array[Vector2i] = []
var tree_stamps: OverviewTreeLookup
var crown_stamps: Array = []
var tree_indices: Dictionary
var tree_families: Dictionary
var tree_preset: Dictionary
var individual_trees = true
var elapsed_msec: int
var geography_msec: int
var raster_msec: int
var known_identity = ""
var preview_only = false
var archive_dir = ""
var wrapped = false
var _regions_done = 0
var _regions_total = 0
var basin: Image
var contours: Image
var _kernel = TerrainKernel.new()
var _cancelled = false
var _mutex = Mutex.new()

func cancel() -> void:
	_mutex.lock()
	_cancelled = true
	_mutex.unlock()

func cancelled() -> bool:
	_mutex.lock()
	var value = _cancelled
	_mutex.unlock()
	return value

func _build_basin() -> void:
	# The global bathymetry is shared by every chart scale. Longitude repeats
	# exactly, including the half-texel gutter at the date line.
	var depths = chart_cache.get_or_build("basin:" + str(seed_value),func():
		var origin = (-BAND_SIZE / 2) * BAND_STRIDE + Vector2i.ONE * (BAND_STRIDE / 2)
		return _kernel.seabed_grid(origin,BAND_SIZE,seed_value,[],BAND_STRIDE).to_byte_array())
	basin = Image.create_from_data(BAND_SIZE.x,BAND_SIZE.y,false,Image.FORMAT_RF,depths)

func _chart_key(plan: WorldRegionPlan) -> String:
	var center = Vector2i(WorldGeography.wrap_x(plan.center.x),plan.center.y)
	return str([seed_value,center,plan.seed_value,profile.ocean_island_scale,profile.ocean_coast_complexity])

func _chart_pixels(plan: WorldRegionPlan, detail: Array) -> PackedByteArray:
	var key = _chart_key(plan)
	var near = stride < ATLAS_STRIDE
	if near: detail.append(WorldRegions.materialize(plan,seed_value,profile))
	var cache = coast_cache if near else chart_cache
	var levels = cache.get_or_build(key,func():
		var path = ""
		if not near and not archive_dir.is_empty():
			path = archive_dir.path_join(plan.id.replace(":","_")+".chart")
			var saved = Archive.read(path,key,plan.bounds)
			if not saved.is_empty(): return saved
		var region = detail.back() if near else WorldRegions.cached(plan,seed_value,profile)
		if region.is_empty():
			# A trip around the planet must not evict the player's local terrain.
			var center = Vector2i(WorldGeography.wrap_x(plan.center.x),plan.center.y)
			region = _kernel.archipelago_geography(center,WorldRegionPlanner.REACH,seed_value,plan.seed_value,
				profile.ocean_island_scale,-1,-1,profile.ocean_coast_complexity)
		var result = {}
		var step = CHART_STRIDE if near else ATLAS_STRIDE
		while step < (ATLAS_STRIDE if near else BAND_STRIDE*2):
			result[step] = _kernel.overview_region(region,step)
			step *= 2
		Archive.write(path,key,result)
		return result)
	return levels[stride]

func chart_progress() -> float:
	_mutex.lock()
	var result = float(_regions_done) / maxi(1, _regions_total)
	_mutex.unlock()
	return result

func _blit_chart(plan: WorldRegionPlan, pixels: PackedByteArray) -> void:
	var span = Archive.span(plan.bounds,stride)
	var patch = Image.create_from_data(span.size.x,span.size.y,false,Image.FORMAT_RGBA8,pixels)
	image.blit_rect(patch,Rect2i(Vector2i.ZERO,span.size),span.position - bounds.position / stride)

# Run the first band in two lanes. Leave a worker available to animate
# loading even with a two-thread Godot pool. Each lane owns alternate
# slots. The chart is assembled in plan order only after both finish.
func _survey_lane(plans: Array[WorldRegionPlan], patches: Array[PackedByteArray], start: int) -> void:
	for i in range(start, plans.size(), 2):
		if cancelled(): return
		var pixels = _chart_pixels(plans[i], [])
		_mutex.lock()
		patches[i] = pixels
		_regions_done += 1
		_mutex.unlock()

func _build_chart(size: Vector2i) -> void:
	image = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	image.fill(Color(0,0,0,0))
	structures = surface
	ground_pigments = surface
	ground_normals = surface
	tree_lookup = surface
	var plans = WorldRegionPlanner.query(bounds,seed_value,profile)
	var detail = []
	var patches: Array[PackedByteArray] = []
	if wrapped and stride == WORLD_STEP and not plans.is_empty():
		_mutex.lock()
		_regions_done = 0
		_regions_total = plans.size()
		_mutex.unlock()
		patches.resize(plans.size())
		var worker = Thread.new()
		var odd = _survey_lane.bind(plans,patches,1)
		if worker.start(odd,Thread.PRIORITY_LOW) != OK:
			push_warning("Could not start the second chart worker")
			odd.call()
		_survey_lane(plans,patches,0)
		if worker.is_started(): worker.wait_to_finish()
	for i in plans.size():
		if cancelled(): return
		var plan = plans[i]
		var pixels = _chart_pixels(plan,detail) if patches.is_empty() else patches[i]
		_blit_chart(plan,pixels)
	_build_contours(detail)

func _build_contours(regions: Array = []) -> void:
	if stride == 1 or cancelled(): return
	var size = image.get_size()
	var divisions = 1
	if not regions.is_empty():
		divisions = 4 if stride >= CHART_STRIDE else 2
		while divisions > 1 and size.x * size.y * divisions * divisions > 8388608: divisions /= 2
	var complexity = profile.ocean_coast_complexity if profile else 0.0
	var paint = _kernel.overview_contours(size,image.get_data(),bounds.position,stride,divisions,seed_value,regions,complexity)
	contours = Image.create_from_data(size.x*divisions,size.y*divisions,false,Image.FORMAT_R8,paint)

func build() -> void:
	if cancelled(): return
	var started = Time.get_ticks_msec()
	contours = Image.create(1,1,false,Image.FORMAT_R8)
	surface = Image.create(1,1,false,Image.FORMAT_RGBA8)
	surface_mask = Image.create(1,1,false,Image.FORMAT_RGBA8)
	architecture = Image.create(1,1,false,Image.FORMAT_RGBA8)
	roof_coverage = Image.create(1,1,false,Image.FORMAT_R8)
	architecture_uv = Vector4(1,1,0,0)
	surface_uv = Vector4(1,1,0,0)
	tree_grid = Vector4(1,1,0,0)
	crown_summary = Image.create(1,1,false,Image.FORMAT_RGBA8)
	crown_summary_uv = Vector4(1,1,0,0)
	var size = bounds.size / stride
	var origin = bounds.position + Vector2i.ONE * (stride / 2)
	if procedural and stride >= CHART_STRIDE:
		_build_basin()
		_build_chart(size)
		elapsed_msec = Time.get_ticks_msec()-started
		geography_msec = elapsed_msec
		return
	if preview_only:
		var data: Dictionary
		if not procedural:
			# A finite island snapshot is complete and omits ocean-only chunks.
			# Native tile classification needs no habitat or decoration pass.
			data = _kernel.call("overview_raster",origin,size,stride,[],chunks,[],island_survey,false)
		else:
			var regions = WorldRegions.query(bounds.grow(WorldEnvironmentSampler.SAMPLE_MARGIN),seed_value,profile).filter(func(region): return region.has("elevation"))
			if cancelled(): return
			if stride <= 2:
				# Close-up coverage must share the finished land/pond composition.
				# Regional seabed alone can put final coastal land below sea level.
				# This prepares geometry only, leaving decoration and native meshes
				# to their existing jobs. Unknown detail is never classified as sea.
				var environment = WorldEnvironmentSampler.sample(origin,size,seed_value,profile,regions,stride,Callable(),cancelled)
				if cancelled(): return
				data = _kernel.call("overview_raster",origin,size,stride,[],chunks,[],environment.heights,true)
			else:
				data = _kernel.call("overview_preview",origin,size,stride,seed_value,regions,profile.snapshot(),OverviewLandscape.TREE_SCALE)
		image = _native_image(size,data.fields)
		_build_contours()
		structures = _native_image(size,data.structures)
		ground_pigments = _native_image(size,data.pigments)
		ground_normals = _native_image(size,data.normals)
		tree_lookup = Image.create(1,1,false,Image.FORMAT_RGBA8)
		elapsed_msec = Time.get_ticks_msec()-started
		return
	var coast_regions = []
	var heights = island_survey
	var ownerships: Dictionary = {}
	var roots: Dictionary = {}
	var architecture_objects: Dictionary = {}
	var architecture_bounds = bounds.grow(OverviewArchitecture.MARGIN)
	var crown_bounds = bounds
	var collect_crowns = crowns_requested and stride <= 2 and not crown_stamps.is_empty()
	var root_bounds = bounds.grow(TREE_MARGIN)
	if collect_crowns:
		crown_bounds = bounds.grow(OverviewCrownSummary.shadow_margin(crown_shadow_heights,stride))
		root_bounds = crown_bounds.grow(OverviewCrownSummary.root_margin(crown_stamps,stride))
	if stride <= 2: root_bounds = root_bounds.merge(architecture_bounds.grow(OverviewArchitecture.DETAIL_REACH))
	if procedural:
		var regions = WorldRegions.query(root_bounds.merge(bounds.grow(WorldEnvironmentSampler.SAMPLE_MARGIN)), seed_value, profile)
		if cancelled(): return
		if stride == 8: coast_regions = regions
		var prepare = func(recipe: Dictionary, region: Dictionary):
			if not cancelled() and recipe.bounds.size.x >= stride * 2:
				return OverviewLandscape.island(recipe,seed_value,profile,region,stride >= 8,climate)
		var environment = WorldEnvironmentSampler.sample(origin, size, seed_value, profile, regions, stride, prepare, cancelled)
		if cancelled(): return
		heights = environment.heights
		# Preserve the sampled sea floor before the ordinary coastal mask
		# saturates at 256 cells of depth. Reuse the terrain job's own grid.
		if stride >= 2:
			basin = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RF,heights.to_byte_array())
		var collected = {}
		for entry in environment.landforms:
			if cancelled(): return
			if not ownerships.has(entry.region.id):
				ownerships[entry.region.id] = {"owners": entry.identities, "islands": {}}
			# Smaller than two map samples, an islet has no readable canopy detail.
			# Its finished land and water geometry still remain in the height field.
			if entry.recipe.bounds.size.x < stride * 2: continue
			ownerships[entry.region.id].islands[entry.recipe.code] = {"bounds": entry.recipe.bounds,
				"fields": entry.prepared}
			if stride <= 2:
				var source = OceanTerrain.island_baseline(entry.recipe, seed_value, profile, ContentCatalog.built_in(),entry.region)
				_collect_roots(source.chunks, entry.recipe.bounds.position, roots,root_bounds, entry.recipe.get("habitat_origin",entry.recipe.bounds.position))
				OverviewArchitecture.collect(source.chunks,entry.recipe.bounds.position,architecture_bounds.grow(OverviewArchitecture.DETAIL_REACH),architecture_objects,chunks)
				collected[entry.recipe.id] = true
		if stride <= 2:
			# Neighbouring crowns and roofs can cast into the field even when
			# none of their island's ground is visible. Reuse cached baselines
			# without enlarging terrain fields or simulation subscriptions.
			for region: Dictionary in regions:
				for recipe: Dictionary in region.get("landforms",[]):
					if cancelled(): return
					if collected.has(recipe.id) or not recipe.bounds.intersects(root_bounds): continue
					var source = OceanTerrain.island_baseline(recipe,seed_value,profile,ContentCatalog.built_in(),region)
					_collect_roots(source.chunks,recipe.bounds.position,roots,root_bounds,recipe.get("habitat_origin",recipe.bounds.position))
					OverviewArchitecture.collect(source.chunks,recipe.bounds.position,architecture_bounds.grow(OverviewArchitecture.DETAIL_REACH),architecture_objects,chunks)
					collected[recipe.id] = true
	WorldMapSummary.overlay(chunks,map_records,root_bounds,seed_value,profile,cancelled)
	if cancelled(): return
	if stride <= 2:
		# Authoritative loaded cells replace the corresponding procedural roots.
		for root in roots.keys():
			if chunks.has(WorldData.chunk_at(root)): roots.erase(root)
		_collect_roots(chunks, Vector2i.ZERO, roots,root_bounds,climate_offset)
		# Summary overlay may have supplied new authoritative chunks. Clear
		# baseline objects in those chunks before applying their full snapshots.
		for cell in architecture_objects.keys():
			if chunks.has(WorldData.chunk_at(Vector2i(cell.x,cell.y))): architecture_objects.erase(cell)
		OverviewArchitecture.collect(chunks,Vector2i.ZERO,architecture_bounds.grow(OverviewArchitecture.DETAIL_REACH),architecture_objects)
	# Summary patches depend on this query area; loaded-only snapshots can
	# still share their identity across views and scales.
	var identity = known_identity
	if not identity.is_empty() and not map_records.is_empty(): identity += ":"+str(root_bounds)
	var geography := {"enabled":climate,"offset":climate_offset,"seed":climate_seed,"size":finite_size}
	var known = OverviewLandscape.known_fields(chunks,seed_value,identity,geography)
	geography_msec = Time.get_ticks_msec() - started
	if cancelled(): return
	var data: Dictionary = _kernel.call("overview_raster",origin,size,stride,known,chunks,ownerships.values(),heights,procedural)
	if data.is_empty(): return
	image = _native_image(size,data.fields)
	_build_contours(coast_regions)
	structures = _native_image(size,data.structures)
	ground_pigments = _native_image(size,data.pigments)
	ground_normals = _native_image(size,data.normals)
	if stride <= 2 and visuals != null:
		_build_native_surface()
		architecture_bounds = _occupied(architecture_bounds,architecture_objects,OverviewArchitecture.DETAIL_REACH+1)
		var structure_images = OverviewArchitecture.build(architecture_bounds,stride,architecture_objects,visuals,terrain_ink,cancelled,seed_value,geography)
		architecture = structure_images[0]
		# The distant pass integrates wall and floor coverage while panning.
		# Transparent texels must contribute neither colour nor a dark fringe.
		architecture.premultiply_alpha()
		roof_coverage = structure_images[1]
		architecture_uv = _field_uv(bounds,architecture_bounds)
	tree_lookup = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	if individual_trees and stride <= 2 and not tree_preset.is_empty() and not roots.is_empty():
		var trees = _occupied(bounds,roots,TREE_MARGIN)
		var first = (trees.position - bounds.position) * 8
		tree_grid = Vector4(bounds.size.x*8,bounds.size.y*8,first.x,first.y)
		tree_lookup = tree_stamps.build(trees,roots,tree_preset,seed_value,tree_indices,tree_roots,cancelled)
	if collect_crowns and not roots.is_empty():
		crown_summary = OverviewCrownSummary.build(crown_bounds,stride,roots,tree_preset,seed_value,tree_indices,crown_stamps,cancelled)
		crown_summary_uv = _field_uv(bounds,crown_bounds)
	elapsed_msec = Time.get_ticks_msec() - started
	raster_msec = elapsed_msec - geography_msec

# A village or a stand occupies only a small part of a coastal view. Trim
# unused margins in whole cells, keeping a clear texel beyond the widest
# stamp for clamped sampling. Terrain and water retain their full bounds.
static func _occupied(area: Rect2i, objects: Dictionary, margin: int, block: int = 1) -> Rect2i:
	var region = Rect2i()
	for key in objects:
		var rect = Rect2i(Vector2i(key.x,key.y)*block,Vector2i.ONE*block)
		region = region.merge(rect) if region.has_area() else rect
	if region.has_area():
		region = region.grow(margin).intersection(area)
	if not region.has_area(): return Rect2i(area.position,Vector2i(2,2))
	return region

static func _field_uv(field: Rect2i, bounds: Rect2i) -> Vector4:
	var scale = Vector2(field.size)/Vector2(bounds.size)
	var offset = Vector2(field.position-bounds.position)/Vector2(bounds.size)
	return Vector4(scale.x,scale.y,offset.x,offset.y)

func _build_native_surface() -> void:
	# Only resident chunks and their immediate neighbours supply an exact
	# stencil. Beyond that, use the geographic field unchanged.
	var block = WorldTypes.CHUNK_SIZE
	var area = _occupied(bounds,chunks,block+2,block)
	if finite_size > 0:
		var finite = Rect2i(0,0,finite_size,finite_size).grow(2)
		if not finite.intersects(area): return
		area = area.intersection(finite)
	surface_uv = _field_uv(bounds,area)
	var images = OverviewSurface.new(chunks,visuals,terrain_ink,terrain_mask,finite_size).build(area,stride,cancelled)
	surface = images[0]
	surface_mask = images[1]


func _collect_roots(source: Dictionary, offset: Vector2i, roots: Dictionary, area: Rect2i, habitat_origin: Vector2i = Vector2i.ZERO) -> void:
	for coords in source:
		for local in source[coords].objects:
			if source[coords].objects[local] != WorldTypes.Tile.TREE: continue
			var pos = offset + coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if not area.has_point(pos): continue
			var family = tree_preset
			if not tree_families.is_empty():
				var name = TileVisuals.tree_family(source, pos - offset, habitat_origin, climate_seed, climate)
				family = tree_families[name]
			roots[pos] = family

func _native_image(size: Vector2i, pixels: PackedColorArray) -> Image:
	var result = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBAF,pixels.to_byte_array())
	result.convert(Image.FORMAT_RGBA8)
	return result
