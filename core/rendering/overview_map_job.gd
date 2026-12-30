class_name OverviewMapJob
extends RefCounted

const TREE_MARGIN = 16
const CHART_STRIDE = 16
const WORLD_STEP = 256
const BAND_STRIDE = 1024
const BAND_SIZE = Vector2i(WorldGeography.CIRCUMFERENCE,WorldGeography.HALF_HEIGHT * 2) / BAND_STRIDE
const ATLAS_STRIDE = 64

var bounds: Rect2i
var stride: int
var seed_value: int
var streamed: bool
var climate = false
var climate_offset = Vector2i.ZERO
var climate_seed: int
var finite_size = 0
var island_survey = PackedFloat32Array()
var chunks: Dictionary
var map_records = PackedInt32Array()
var revision: int
var epoch: int
var task_id = -2
var image: Image
var coast_index: Image
var coast_tiles: Image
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
var source: MapPages
var pages = {}
var _archive: MapPages
var needs_basin := true
var depths = PackedByteArray()
var wrapped = false
var _regions_done = 0
var _regions_total = 0
var basin: Image
var contours: Image
var _kernel = RenderKernel.new()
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

# Only the initial, world-wide job uses disk. Decode the archive on one
# worker, then let the main thread request any missing or invalid pages.
func start_survey() -> void:
	_archive = source.archive_reader()
	if not _archive:
		schedule()
		return
	_regions_total = MapPages.footprint(bounds,stride).get_area()
	task_id = WorkerThreadPool.add_task(_read_archive,false,"Read saved chart")

func _read_archive() -> void:
	var area := MapPages.footprint(bounds,stride)
	var basin_page = _archive.archived(Vector3i.ZERO)
	if basin_page != null: depths = basin_page
	for y in range(area.position.y,area.end.y):
		if cancelled(): return
		for x in range(area.position.x,area.end.x):
			var pos := Vector2i(x,y)
			var data = _archive.archived(MapPages.key(pos,stride))
			if data != null: pages[pos] = data
		_mutex.lock()
		_regions_done = pages.size()
		_mutex.unlock()

func finish_archive() -> bool:
	if not _archive: return false
	source.packaged_pages += _archive.packaged_pages
	_archive = null
	task_id = -2
	return true

# Acquire pages on the main thread. Only complete immutable snapshots
# enter the worker pool, so losing the network cannot stall shutdown.
func schedule(priority: bool = false) -> void:
	if task_id != -2: return
	if cancelled():
		task_id = -1
		return
	if streamed:
		var step = 1 if stride <= 2 else stride
		var area = bounds.grow(48) if stride == 1 or stride == 2 and (individual_trees or crowns_requested) else bounds
		if needs_basin and stride >= CHART_STRIDE and depths.is_empty():
			var data = source.fetch(Vector3i.ZERO)
			if data == null: return
			depths = data
		_regions_total = MapPages.footprint(area,step).get_area()
		var ready = source.collect(area,step,pages,wrapped and stride == WORLD_STEP)
		_regions_done = pages.size()
		if not ready: return
	task_id = WorkerThreadPool.add_task(build,priority,"Draw geographic pages")

func chart_progress() -> float:
	_mutex.lock()
	var done: int = _regions_done
	_mutex.unlock()
	return float(done) / maxi(1,_regions_total)

func _build_contours(heights: PackedFloat32Array) -> void:
	if not streamed or cancelled(): return
	var size = image.get_size()
	var paint = _kernel.overview_contours(size,heights)
	contours = Image.create_from_data(size.x,size.y,false,Image.FORMAT_R8,paint)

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
	var heights = island_survey
	var bins = PackedByteArray()
	if streamed:
		var fields = _kernel.map_fields(bounds,stride,pages,wrapped)
		if fields.is_empty(): return
		heights = fields.heights
		bins = fields.values
		if stride >= CHART_STRIDE:
			if fields.has("coast_index"):
				coast_index = Image.create_from_data(fields.coast_grid.x,fields.coast_grid.y,false,Image.FORMAT_RGB8,fields.coast_index)
				coast_tiles = Image.create_from_data(fields.coast_size.x,fields.coast_size.y,false,Image.FORMAT_RGBA8,fields.coast_tiles)
			if needs_basin:
				basin = Image.create_from_data(BAND_SIZE.x,BAND_SIZE.y,false,Image.FORMAT_R8,depths)
			image = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBA8,bins)
			# At the smallest scales a screen pixel covers several soundings.
			# Average measured land fractions, never the signs of the heights.
			if coast_index: image.generate_mipmaps()
			structures = surface
			ground_pigments = surface
			ground_normals = surface
			tree_lookup = surface
			if not coast_index: _build_contours(heights)
			elapsed_msec = Time.get_ticks_msec()-started
			geography_msec = elapsed_msec
			return
		# Even a 1 m sheet stays visible during rapid zoom-out. Use its
		# measured depths so the outgoing sea matches the arriving chart.
		basin = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RF,heights.to_byte_array())
		if stride <= 2:
			var base: Dictionary = fields.chunks
			for coords in base:
				base[coords].source_id = str([seed_value,coords])
				base[coords].source_revision = 0
			WorldMapSummary.overlay(base,map_records,bounds.grow(48))
			base.merge(chunks,true)
			chunks = base
	if preview_only:
		var preview = _kernel.overview_raster(origin,size,stride,[],chunks,bins,heights,streamed)
		if preview.is_empty(): return
		image = _native_image(size,preview.fields)
		_build_contours(heights)
		structures = _native_image(size,preview.structures)
		ground_pigments = _native_image(size,preview.pigments)
		ground_normals = _native_image(size,preview.normals)
		tree_lookup = surface
		elapsed_msec = Time.get_ticks_msec()-started
		return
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
	if cancelled(): return
	if stride <= 2:
		_collect_roots(chunks,Vector2i.ZERO,roots,root_bounds,climate_offset)
		OverviewArchitecture.collect(chunks,Vector2i.ZERO,architecture_bounds.grow(OverviewArchitecture.DETAIL_REACH),architecture_objects)
	var identity = known_identity
	if streamed: identity += ":"+str(bounds)+":"+str(stride)
	var geography := {"enabled":climate,"offset":climate_offset,"seed":climate_seed,"size":finite_size}
	var known = OverviewLandscape.known_fields(chunks,seed_value,identity,geography)
	geography_msec = Time.get_ticks_msec() - started
	if cancelled(): return
	var data: Dictionary = _kernel.call("overview_raster",origin,size,stride,known,chunks,bins,heights,streamed)
	if data.is_empty(): return
	image = _native_image(size,data.fields)
	_build_contours(heights)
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
