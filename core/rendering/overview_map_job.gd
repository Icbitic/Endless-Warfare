class_name OverviewMapJob
extends RefCounted

const DETAIL_HALO = 48
const CHART_STRIDE = 16
const WORLD_STEP = 256
const BAND_STRIDE = 1024
const BAND_SIZE = Vector2i(WorldGeography.CIRCUMFERENCE,WorldGeography.HALF_HEIGHT * 2) / BAND_STRIDE
const ATLAS_STRIDE = 64

var bounds: Rect2i
var stride: int
var streamed: bool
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
var architecture: Image
var architecture_uv = Vector4(1,1,0,0)
var elapsed_msec: int
var geography_msec: int
var raster_msec: int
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
		var area = bounds.grow(DETAIL_HALO) if stride == 1 else bounds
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
	if cancelled(): return
	var size = image.get_size()
	var paint = _kernel.overview_contours(size,heights)
	contours = Image.create_from_data(size.x,size.y,false,Image.FORMAT_R8,paint)

func build() -> void:
	if cancelled(): return
	var started = Time.get_ticks_msec()
	contours = Image.create(1,1,false,Image.FORMAT_R8)
	architecture = Image.create(1,1,false,Image.FORMAT_RGBA8)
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
			structures = architecture
			if not coast_index: _build_contours(heights)
			elapsed_msec = Time.get_ticks_msec()-started
			geography_msec = elapsed_msec
			return
		# Even a 1 m sheet stays visible during rapid zoom-out. Use its
		# measured depths so the outgoing sea matches the arriving chart.
		basin = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RF,heights.to_byte_array())
		if stride <= 2:
			var base: Dictionary = fields.chunks
			WorldMapSummary.overlay(base,map_records,bounds.grow(DETAIL_HALO))
			base.merge(chunks,true)
			chunks = base
	if cancelled(): return
	var known := [] if preview_only else OverviewLandscape.levels(chunks,stride)
	geography_msec = Time.get_ticks_msec() - started
	if cancelled(): return
	var data: Dictionary = _kernel.call("overview_raster",origin,size,stride,known,chunks,bins,heights,streamed)
	if data.is_empty(): return
	image = _native_image(size,data.fields)
	_build_contours(heights if streamed else data.heights)
	structures = architecture if stride <= 2 else _native_image(size,data.structures)
	if not preview_only and stride <= 2 and not cancelled():
		var area := bounds.grow(OverviewArchitecture.MARGIN)
		var objects := OverviewArchitecture.collect(chunks,area)
		if not objects.is_empty():
			area = _occupied(area,objects)
			architecture = OverviewArchitecture.chart_plan(area,objects)
			architecture_uv = _field_uv(bounds,area)
	elapsed_msec = Time.get_ticks_msec() - started
	raster_msec = elapsed_msec - geography_msec

# Keep a transparent border around the cropped plan for clamped sampling.
static func _occupied(area: Rect2i, objects: Dictionary) -> Rect2i:
	var region := Rect2i()
	for key: Vector3i in objects:
		var rect := Rect2i(Vector2i(key.x,key.y),Vector2i.ONE)
		region = region.merge(rect) if region.has_area() else rect
	return region.grow(OverviewArchitecture.MARGIN).intersection(area)

static func _field_uv(field: Rect2i, bounds: Rect2i) -> Vector4:
	var scale = Vector2(field.size)/Vector2(bounds.size)
	var offset = Vector2(field.position-bounds.position)/Vector2(bounds.size)
	return Vector4(scale.x,scale.y,offset.x,offset.y)

func _native_image(size: Vector2i, pixels: PackedColorArray) -> Image:
	var result = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBAF,pixels.to_byte_array())
	result.convert(Image.FORMAT_RGBA8)
	return result
