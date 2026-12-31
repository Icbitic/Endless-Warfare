class_name LandscapeOverview
extends Node2D

# A bounded, world-aligned landscape texture. Worker results contain data only;
# all textures, materials and scene changes stay on the client thread.
const TARGET_SIZE = Vector2i(640, 400)
const GUARD = 32
const ISLAND_MARGIN = Vector2i(384,192)
const PREDICTION_FRAMES = 40
const PAN_DETAIL_SPAN = 1100.0
const MAX_RASTER_SAMPLES = 1024 * 1024 # RenderKernel::overview_raster
# The complete charts and their sparse shared coast survey live
# outside the local, revision-dependent LRU.
const WORLD_STEP = OverviewMapJob.WORLD_STEP
const WARM_SIZE = Vector2i(400,250)
const UPLOAD_BUDGET = 6 * 1024 * 1024
var world: WorldData
var active = false
var _display: Sprite2D
var _material: ShaderMaterial
var _lighting_inputs: Array = []
var _view_inputs: Array = []
# Keep an outgoing survey registered to its world cells during refinement.
var _names = preload("res://core/rendering/chart_names.gd").new()
var _sites = preload("res://core/rendering/chart_sites.gd").new()
var _previous: Sprite2D
var _previous_cover = Rect2i()
var _previous_stride = 0
var _blend = 1.0
var _backdrop: Sprite2D
var _backdrop_material: ShaderMaterial
var _basin_texture: ImageTexture
var _job: OverviewMapJob
var _pending_textures: Dictionary = {}
var _preview_job: OverviewMapJob
var _survey: OverviewMapJob
var _charts: Dictionary = {}
var _eager = false
var _covered_preview = false
var preview_builds = 0
var preview_msec = 0
var _cover = Rect2i()
var _stride = 0
var _revision = -1
var _epoch = 0
var _origin = Vector2i.ZERO
var _cells = Rect2i()
var _overlapping_view = false
var builds = 0
var discarded = 0
var last_build_msec = 0
var geography_msec = 0
var raster_msec = 0
var allow_prewarm = true
var _loaded_snapshot: Dictionary = {}
var _completed: Array[Dictionary] = []
var _cache_revision = -1
var cache_hits = 0
const COMPLETED_LIMIT = 6
const ARCHITECTURE_CACHE_BYTES = 32 * 1024 * 1024

func _ready() -> void:
	_material = ShaderMaterial.new()
	_material.shader = preload("res://core/rendering/landscape_overview.gdshader")
	_backdrop_material = ShaderMaterial.new()
	_backdrop_material.shader = _material.shader
	_backdrop_material.set_shader_parameter("backdrop_only",true)
	_backdrop = Sprite2D.new()
	_backdrop.centered = false
	var blank = Image.create(1,1,false,Image.FORMAT_RGBA8)
	blank.fill(Color.WHITE)
	_backdrop.texture = ImageTexture.create_from_image(blank)
	_backdrop.material = _backdrop_material
	add_child(_backdrop)
	_display = Sprite2D.new()
	_display.centered = false
	_display.material = _material
	add_child(_display)
	_previous = Sprite2D.new()
	_previous.centered = false
	_previous.hide()
	add_child(_previous)
	add_child(_names)
	add_child(_sites)

func _materials() -> Array:
	return [_material,_backdrop_material,_previous.material] if _previous.visible else [_material,_backdrop_material]

func _finish_blend() -> void:
	_material.set_shader_parameter("other_contours",null)
	_material.set_shader_parameter("shore_mix",0.0)
	_previous.hide()
	_previous.material = null
	_previous.texture = null
	_previous_cover = Rect2i()
	_blend = 1.0

# An island sheet belongs to its world cells. A drag can expose one edge
# without changing any of the pixels in the rest of the viewport. A zoom
# out past this level still retires the sheet in favour of a wider chart.
func _coverage_weight(bounds: Rect2i, step: int) -> float:
	if bounds.encloses(_cells) or not _charts.has(WORLD_STEP): return 1.0
	if not bounds.intersects(_cells): return 0.0
	if step == _requested_stride(_cells.size): return 1.0
	var overlap = bounds.intersection(_cells).size
	var fraction = Vector2(overlap) / Vector2(_cells.size)
	return smoothstep(0.84,1.0,minf(fraction.x,fraction.y))

func _exposed_edges(bounds: Rect2i) -> Vector4:
	if bounds.encloses(_cells) or not _charts.has(WORLD_STEP): return Vector4.ZERO
	var low = bounds.position - _cells.position
	var high = _cells.end - bounds.end
	return Vector4(low.x,low.y,high.x,high.y).max(Vector4.ZERO)

func _advance_blend(delta: float) -> void:
	if not _previous.visible: return
	_blend = minf(1.0,_blend+minf(delta,0.05)/LandscapeTransition.BLEND_SECONDS)
	var coverage = _coverage_weight(_previous_cover,_previous_stride)
	if _blend >= 1.0 or not active or coverage == 0.0 or not _previous_cover.intersects(_cells):
		_finish_blend()
		return
	_previous.position = Vector2(_previous_cover.position - _origin) * WorldTypes.CELL_SIZE
	_previous.material.set_shader_parameter("exposed_edges",_exposed_edges(_previous_cover))
	var weight = coverage*(1.0-smoothstep(0.0,1.0,_blend))
	_previous.material.set_shader_parameter("layer_opacity",weight)
	if _material.get_shader_parameter("other_contours"):
		_material.set_shader_parameter("shore_mix",weight)
		_previous.material.set_shader_parameter("shore_mix",1.0-weight)

func _keep_previous(entry: Dictionary) -> void:
	_previous_cover = _cover
	_previous_stride = _stride
	_previous.texture = _display.texture
	_previous.scale = _display.scale
	_previous.position = _display.position
	# Share the textures. Only the outgoing transform and uniforms differ.
	_previous.material = _material.duplicate()
	var coverage = _coverage_weight(_previous_cover,_previous_stride)
	_previous.material.set_shader_parameter("layer_opacity",coverage)
	_previous.material.set_shader_parameter("exposed_edges",_exposed_edges(_previous_cover))
	_previous.show()
	_blend = 0.0
	# Both paints trace the same interpolated sea level. Fading two already
	# inked maps would split the pen wherever their samples differ.
	if _stride != entry.stride and mini(_stride,entry.stride) < OverviewMapJob.CHART_STRIDE:
		_share_coast(_material,_material.get_shader_parameter("map_contours"),_cover,_stride,_display.texture)
		_share_coast(_previous.material,entry.contours,entry.bounds,entry.stride,entry.fields)
		_material.set_shader_parameter("shore_mix",coverage)
		_previous.material.set_shader_parameter("shore_mix",1.0-coverage)

func _share_coast(material: ShaderMaterial, contours: Texture2D, bounds: Rect2i, step: int, field: Texture2D) -> void:
	# The atlas uses a sparse coast survey and a 1×1 placeholder contour.
	var size = Vector2i(field.get_size()) * step
	# Wrapped charts include a single padding texel beyond the date line.
	var start = bounds.position if size == bounds.size else -size/2
	start += world.climate_offset
	material.set_shader_parameter("other_contours",contours)
	material.set_shader_parameter("other_chart",Vector4(start.x,start.y,size.x,size.y))

func configure(visuals: TileVisuals) -> void:
	for material in _materials():
		material.set_shader_parameter("water_noise",visuals.water_noise)

func set_environment_parameter(key: String, value: Variant) -> void:
	if key == "world_solar_days": _sites.days = value
	if key in ["world_ambient_tint","world_twilight","world_season","geographic_climate","climate_auto_weather",
			"world_solar_days","climate_seed","weather_snow_cover","weather_ice","weather_light"]:
		for material in _materials(): material.set_shader_parameter(key, value)

func bind_world(value: WorldData, chart_dir: String = "") -> void:
	_eager = value and value.is_ocean() and value.is_streamed() and not chart_dir.is_empty()
	if _eager and DirAccess.make_dir_recursive_absolute(chart_dir) == OK:
		value.pages.archive_dir = chart_dir
	if _survey: _survey.cancel()
	_charts.clear()
	for material in [_material,_backdrop_material]:
		material.set_shader_parameter("has_survey",false)
		material.set_shader_parameter("coast_index",null)
		material.set_shader_parameter("coast_tiles",null)
		material.set_shader_parameter("coast_coverage",null)
	_backdrop_material.set_shader_parameter("backdrop_only",true)
	_backdrop_material.set_shader_parameter("regional_chart",false)
	for key in ["fields","map_contours","world_basin"]:
		_backdrop_material.set_shader_parameter(key,null)
	_lighting_inputs.clear()
	_view_inputs.clear()
	_epoch += 1
	if _job: _job.cancel()
	if _preview_job: _preview_job.cancel()
	world = value
	_names.bind_world(value)
	_sites.bind_world(value)
	_cover = Rect2i()
	_stride = 0
	_revision = -1
	_covered_preview = false
	_finish_blend()
	_display.texture = null
	_basin_texture = null
	_completed.clear()
	_loaded_snapshot.clear()
	_cache_revision = -1

# Publish one complete atlas while the local island loads. Mip levels
# integrate the same dry fractions at every continental zoom.
func _poll_survey() -> void:
	if _survey:
		_survey.schedule()
		if _survey.task_id == -2: return
		if _survey.task_id >= 0:
			if not WorkerThreadPool.is_task_completed(_survey.task_id): return
			WorkerThreadPool.wait_for_task_completion(_survey.task_id)
		if not _survey.cancelled() and _survey.finish_archive(): return
		if not _survey.cancelled() and _survey.epoch == _epoch and _survey.image:
			var chart = _entry(_survey)
			_charts[_survey.stride] = chart
			if _survey.stride == WORLD_STEP:
				# All coarse levels trace these same regional samples, including
				# the fallback behind a pan that outruns a page download.
				if _survey.coast_index:
					var index = ImageTexture.create_from_image(_survey.coast_index)
					var tiles = ImageTexture.create_from_image(_survey.coast_tiles)
					for material in _materials():
						material.set_shader_parameter("coast_index",index)
						material.set_shader_parameter("coast_tiles",tiles)
						material.set_shader_parameter("coast_coverage",chart.fields)
						material.set_shader_parameter("has_survey",true)
				# Use the resident atlas only underneath uncovered margins.
				_set_geography(_backdrop_material,chart)
				_backdrop_material.set_shader_parameter("backdrop_only",false)
		_survey = null
	if not _eager or _charts.has(WORLD_STEP): return
	_survey = _new_job(Rect2i(),WORLD_STEP)
	_survey.start_survey()

func chart_progress() -> float:
	if not _eager or _charts.has(WORLD_STEP): return 1.0
	if not _survey or _survey.epoch != _epoch: return 0.0
	return _survey.chart_progress()*0.98

func sync(cells: Rect2i, origin: Vector2i, enabled: bool, toward: Vector3, tint: Color, energy: float, ambient: float, lighting: bool, view_width: float = 0.0, fallback_only: bool = false) -> void:
	var motion = cells.get_center()-_cells.get_center() if _cells.has_area() else Vector2i.ZERO
	var dragging = enabled and motion != Vector2i.ZERO and absi(cells.size.x-_cells.size.x) <= 1 and _cells.intersects(cells)
	var zooming_in = cells.size.x + 1 < _cells.size.x
	_overlapping_view = _cells.intersects(cells)
	if not _overlapping_view and _previous.visible: _finish_blend()
	_origin = origin
	_cells = cells
	_advance_blend(get_process_delta_time())
	var width = view_width if view_width > 0.0 else float(maxi(cells.size.x,cells.size.y))
	var light_inputs = [toward,tint,energy,ambient,lighting]
	if light_inputs != _lighting_inputs:
		_lighting_inputs = light_inputs
		var linear_tint = tint.srgb_to_linear()
		for material in _materials():
			material.set_shader_parameter("toward_sun",toward)
			material.set_shader_parameter("sun_colour",Vector3(linear_tint.r,linear_tint.g,linear_tint.b))
			material.set_shader_parameter("sun_energy",energy)
			material.set_shader_parameter("ambient_fill",ambient)
			material.set_shader_parameter("lighting_enabled",lighting)
	var cell_pixels = get_global_transform_with_canvas().x.length()*WorldTypes.CELL_SIZE
	var view_inputs = [cells,origin,cell_pixels,width,world.is_streamed()]
	var moving = view_inputs != _view_inputs
	if moving:
		_view_inputs = view_inputs
		_backdrop_material.set_shader_parameter("backdrop_depth",128.0 if world.is_streamed() or not world.island_survey.is_empty() else 32.0)
		_backdrop.position = Vector2(_cells.position-_origin)*WorldTypes.CELL_SIZE
		_backdrop.scale = Vector2(_cells.size)*WorldTypes.CELL_SIZE
		for material in _materials():
			material.set_shader_parameter("cell_pixels",cell_pixels)
			material.set_shader_parameter("map_span",width)
		_backdrop_material.set_shader_parameter("field_phase_native",Vector2(posmod(cells.position.x,8192),posmod(cells.position.y,8192))*8.0)
		_backdrop_material.set_shader_parameter("backdrop_size_native",Vector2(cells.size)*8.0)
		_backdrop_material.set_shader_parameter("geography_origin",Vector2(cells.position+world.climate_offset))
		_backdrop_material.set_shader_parameter("geography_size",Vector2(cells.size))
	if _cover.has_area(): _display.position = Vector2(_cover.position - _origin) * WorldTypes.CELL_SIZE
	# Stop work for an abandoned destination even while a fallback is active.
	if _preview_job and not _preview_job.bounds.intersects(cells): _preview_job.cancel()
	# Start extending the leading edge before the camera gets there.
	# Use the same footprint for cancellation and cache lookup.
	var lead = Vector2i.ZERO
	var near_sheet = width < PAN_DETAIL_SPAN
	if dragging and _charts.has(WORLD_STEP) and near_sheet and not fallback_only:
		var limit = (cells.size/2).min(ISLAND_MARGIN)
		lead = (motion*PREDICTION_FRAMES).clamp(-limit,limit)
	var ahead_area = cells.merge(Rect2i(cells.position+lead,cells.size))
	if _job:
		var left_area = _job.stride != OverviewMapJob.BAND_STRIDE and not _job.bounds.intersects(cells)
		var target = _requested_stride(_map_area(cells).size)
		# Reversing a zoom can restore the exact displayed survey, even
		# after requesting a larger patch at the same sample spacing.
		var superseded = _matches(ahead_area,target)
		# A chunk refresh can make _matches false even after a U-turn.
		# Don't spend the next second loading pages behind the camera.
		if lead != Vector2i.ZERO and _job.stride == target and _stride == target:
			if _cover.encloses(cells) and not _job.bounds.encloses(ahead_area):
				var offset = _job.bounds.get_center() - cells.get_center()
				if Vector2(offset).dot(Vector2(lead)) < 0.0: superseded = true
		# Keep the first regional sheet when diving from the globe. It can
		# add relief while the closer survey loads. After that, spend page
		# requests only on the destination scale.
		if _charts.has(WORLD_STEP) and _stride != WORLD_STEP and _job.task_id == -2 and _job.stride != target:
			superseded = true
		if _job.stride > target and _stride <= target: superseded = true
		if _job.stride < target and not _job.bounds.encloses(cells): superseded = true
		if left_area or (enabled and superseded) or (not enabled and _job.stride >= OverviewMapJob.ATLAS_STRIDE):
			_job.cancel()
	# A loaded chunk changes the revision. Old textures may still be
	# displayed during the handoff, but can never be adopted from cache
	# again. Only the procedural chart is independent of terrain edits.
	if world.revision != _cache_revision:
		_cache_revision = world.revision
		_completed = _completed.filter(func(entry): return entry.revision == _source_revision(entry.stride))
		if _job and not enabled and has_coverage(cells) and _job.revision != _source_revision(_job.stride):
			_job.cancel()
	# The session finishes choosing its archive directory during world_replaced.
	if _survey or (_eager and not _charts.has(WORLD_STEP)): _poll_survey()
	_finish_preview()
	# Upload a speculative map once the camera settles. A live transition
	# still takes priority over every other use of the transfer budget.
	if _job:
		if _job.cancelled() or not _cover.intersects(cells) or (enabled or not moving) and not _previous.visible:
			_finish_job()
		elif enabled:
			_job.schedule()
	# Only a zoom or a departure from the entire sheet needs a parent.
	if enabled and _charts.has(WORLD_STEP):
		var band = _requested_stride(cells.size)
		var departed = _coverage_weight(_cover,_stride) == 0.0
		if _charts.has(band):
			if _stride != band and _can_present(_charts[band]): _adopt(_charts[band])
		elif departed or (_stride == WORLD_STEP and not _previous.visible):
			# Use a cached parent on arrival. While zooming on the same
			# island, go straight to the requested sheet without stepping
			# through every intermediate level in the cache.
			var parent: Dictionary = _charts[WORLD_STEP]
			for entry in _completed:
				if entry.stride >= band and entry.stride < parent.stride and entry.bounds.encloses(cells):
					parent = entry
			if departed or parent.stride < _stride: _adopt(parent)
	_update_edges()
	_names.sync(cells, origin, width, cell_pixels, enabled and has_coverage(cells))
	# Settlement records are world coordinates. The resident coast remains
	# accurate under them while a new relief sheet is in flight.
	_sites.sync(cells,origin,width,cell_pixels,enabled and has_coverage(cells),lighting)
	if not enabled and not allow_prewarm: return
	# Warm the next landscape view while detailed chunks are already visible.
	# This changes no tree artwork and does not issue simulation subscriptions.
	var requested = _map_area(cells) if enabled else _map_area(cells,WARM_SIZE)
	# Prepare twice the area needed in each direction. Let a close
	# camera pan within the outer half before moving the warm map.
	var required = requested.merge(ahead_area) if enabled else _map_area(cells,WARM_SIZE/2)
	var step = _requested_stride(requested.size)
	# Keep the finished fallback steady while arriving chunks replace it.
	# A player actually viewing the map still gets live terrain revisions.
	if enabled and fallback_only and not _covered_preview and _stride == step and _cover.encloses(cells):
		return
	if _matches(required,step):
		# On approach, spend spare bandwidth on the next finer survey
		# instead of the edge we're zooming past. Skip gameplay pages.
		if enabled and _charts.has(WORLD_STEP) and (zooming_in or not moving):
			var next_size = cells.size*4/5 if zooming_in else cells.size*5/4
			var next_step = _requested_stride(next_size)
			if next_step != step and next_step >= 4 and next_step < WORLD_STEP:
				var next = Rect2i(cells.get_center()-next_size/2,next_size)
				world.pages.prefetch(sample_bounds(next,next_step),next_step)
				return
		if world.is_streamed(): world.pages.predict(requested,motion,1 if step <= 2 else step)
		return
	# Download and rasterise the next sheet while the current pair blends.
	# Only publication must wait. Never start a redundant job for a cache hit.
	if enabled and _charts.has(step): return
	var reserve := {}
	for entry in _completed:
		if entry.stride != step or entry.revision != _source_revision(step): continue
		if entry.bounds.grow(-GUARD * step / 2).encloses(required):
			# A predicted sheet is ready, but the camera may turn back.
			# Leave the current sheet centred until we need the extension.
			if enabled and _matches(cells,step): return
			if not _can_present(entry): return
			_adopt(entry)
			cache_hits += 1
			return
		# A reversal can outrun prediction while still being completely
		# covered by the sheet we just left. Reuse it during the extension.
		if reserve.is_empty() and entry.bounds.encloses(cells): reserve = entry
	if enabled and not _cover.encloses(cells) and not reserve.is_empty() and _can_present(reserve):
		_adopt(reserve)
		cache_hits += 1
	# At regional scales the first raster is already the final result.
	var regional = world.is_streamed() and step > 2
	if enabled and world.is_streamed() and not regional and not has_coverage(cells) and _preview_job == null:
		# A cold island sheet may need over a hundred detail pages.
		# Show the adjacent coastal scale while those pages arrive.
		var cover_step = 4 if step == 2 and _survey else step
		_preview_job = _new_job(requested,cover_step)
		_preview_job.preview_only = true
		_preview_job.schedule(true)
	if not regional and _preview_job and not has_coverage(cells) and _job == null: return
	if _job:
		# While a fully downloaded island is rasterising, overlap the
		# next transfer with worker and upload time. The one-page speculative
		# limit still leaves four slots for a reversal or a zoom.
		if (lead != Vector2i.ZERO and step <= 2 and _job.stride == step
				and _job.task_id != -2 and not _job.cancelled()):
			var projected = _job.bounds.grow(OverviewMapJob.DETAIL_HALO)
			projected.position += (motion*PREDICTION_FRAMES).clamp(-projected.size/2,projected.size/2)
			world.pages.prefetch(projected,1)
		# Finishing a useful neighbouring scale is cheaper than repeatedly
		# throwing away geography as a smooth zoom crosses its padded bounds.
		return
	if _survey and _survey.stride == step: return
	# A predicted sheet already includes both margins and a raster guard.
	# Never snap it out again to the next page, which can exceed the sample
	# budget and leave a subsequent zoom centred on an old prediction.
	var padded = enabled and _charts.has(WORLD_STEP) and step <= 2 and near_sheet and not fallback_only
	if padded:
		var margin = island_margin(requested.size,step,ISLAND_MARGIN)
		# Shift the same bounded footprint into the direction of travel. A
		# fast camera can move many cells while the worker paints the sheet.
		# Do not inflate the orthogonal margin for a straight drag.
		var prediction = lead
		if lead != Vector2i.ZERO:
			var axis = 0 if absi(motion.x) >= absi(motion.y) else 1
			var cross = 1 - axis
			margin[cross] = mini(margin[cross],maxi(64,absi(lead[cross])/2))
			margin[axis] = mini(margin[axis],requested.size[axis]/4)
			var reach = margin[axis]+requested.size[axis]/2
			prediction[axis] = clampi(motion[axis]*PREDICTION_FRAMES,-reach,reach)
		requested = Rect2i(requested.position-margin+prediction,requested.size+2*margin)
	elif enabled and _overlapping_view and world.is_streamed() and step >= 4 and step < WORLD_STEP:
		var ahead = (motion * 24).clamp(-requested.size/4,requested.size/4)
		requested = requested.merge(Rect2i(requested.position+ahead,requested.size))
	_job = _new_job(requested,step,padded)
	_job.schedule()

# The chart depends only on the bound world seed and generation profile.
# Installing a local terrain chunk must not invalidate the entire world map.
func _source_revision(step: int) -> int:
	return 0 if step >= OverviewMapJob.CHART_STRIDE and world.is_streamed() else world.revision

func _matches(cells: Rect2i, step: int) -> bool:
	return not _covered_preview and _stride == step and _revision == _source_revision(step) and _cover.grow(-GUARD * step / 2).encloses(cells)

func has_coverage(cells: Rect2i) -> bool:
	return _display.texture != null and (_cover.encloses(cells) or _charts.has(WORLD_STEP))

func set_presented(value: bool) -> void:
	active = value
	visible = value

func _finish_preview() -> void:
	if not _preview_job: return
	_preview_job.schedule(true)
	if _preview_job.task_id == -2: return
	if _preview_job.task_id >= 0:
		if not WorkerThreadPool.is_task_completed(_preview_job.task_id): return
		WorkerThreadPool.wait_for_task_completion(_preview_job.task_id)
	if not _preview_job.cancelled() and _preview_job.epoch == _epoch and _preview_job.image and _preview_job.bounds.encloses(_cells) and not has_coverage(_cells):
		_adopt(_entry(_preview_job))
		preview_builds += 1
		preview_msec = _preview_job.elapsed_msec
	_preview_job = null

# Keep each finished map atomic. A large batch of textures can exhaust
# the driver's staging space and wait on the GPU halfway through a frame.
# A single image can exceed the budget and then gets a frame of its own.
func _entry(job: OverviewMapJob, textures: Dictionary = {}) -> Dictionary:
	var sources = {"fields":job.image, "contours":job.contours, "structures":job.structures, "architecture":job.architecture}
	var used = 0
	for key in sources:
		if textures.has(key): continue
		var source: Image = sources[key]
		if not job.wrapped and not job.preview_only and used > 0 and used+source.get_data_size() > UPLOAD_BUDGET: return {}
		textures[key] = ImageTexture.create_from_image(source)
		used += source.get_data_size()
	var coverage = job.bounds
	var basin: ImageTexture
	if job.streamed and job.stride >= OverviewMapJob.CHART_STRIDE:
		if not _basin_texture: _basin_texture = ImageTexture.create_from_image(job.basin)
		basin = _basin_texture
	elif job.basin:
		basin = ImageTexture.create_from_image(job.basin)
	if job.wrapped:
		# The shader wraps this one chart over every legal camera centre.
		# Include the retention guard even when the centre sits exactly on
		# the date line and the viewport spans the entire circumference.
		var radius = Vector2i.ONE * (WorldGeography.CIRCUMFERENCE + GUARD * job.stride)
		coverage = Rect2i(-radius,radius*2)
	textures.merge({
		"bounds":coverage, "basin":basin, "stride":job.stride, "revision":job.revision,
		"preview":job.preview_only,
		"wrapped":job.wrapped,
		"architecture_uv":job.architecture_uv,
		"architecture_bytes":job.architecture.get_data_size(),
	})
	return textures

func _finish_job() -> void:
	if not _job: return
	_job.schedule()
	if _job.task_id == -2: return
	if _job.task_id >= 0:
		if not WorkerThreadPool.is_task_completed(_job.task_id): return
		WorkerThreadPool.wait_for_task_completion(_job.task_id)
		_job.task_id = -1
	if not _job.cancelled() and _job.epoch == _epoch and _job.image:
		var entry = _entry(_job,_pending_textures)
		if entry.is_empty(): return
		# A large active view may exceed retention on its own. Present it, but
		# do not make the cache budget a soft limit for square close-up windows.
		if entry.revision == _source_revision(entry.stride) and entry.architecture_bytes <= ARCHITECTURE_CACHE_BYTES:
			_completed.push_front(entry)
		var architecture_bytes = 0
		for cached in _completed:
			architecture_bytes += cached.architecture_bytes
		while not _completed.is_empty() and (_completed.size() > COMPLETED_LIMIT or architecture_bytes > ARCHITECTURE_CACHE_BYTES):
			architecture_bytes -= int(_completed.back().architecture_bytes)
			_completed.pop_back()
		# An older revision remains useful coverage while the fresh snapshot is
		# being built. It is never considered idle/current after an actual edit.
		# A wheel reversal can finish an obsolete level after its replacement.
		# Cache it, but only present a result that brings the view closer to target.
		var goal = _requested_stride(_map_area(_cells).size)
		var useful = entry.stride == goal or (not _charts.has(WORLD_STEP) and entry.stride > mini(goal,_stride) and entry.stride < maxi(goal,_stride))
		# A sustained pan can pass the leading edge during upload. Keep the
		# finished work if it improves coverage around the camera.
		var ready = entry.bounds.encloses(_cells)
		if _charts.has(WORLD_STEP) and entry.stride == goal and (_stride == goal or _stride == WORLD_STEP):
			if not ready and (_stride == WORLD_STEP or not _cover.encloses(_cells)):
				var covered = 0 if _stride == WORLD_STEP else _cover.intersection(_cells).get_area()
				ready = entry.bounds.has_point(_cells.get_center()) and entry.bounds.intersection(_cells).get_area() > covered
			elif _matches(_cells,goal):
				ready = false
		if ready and (useful or not _cover.intersects(_cells)):
			_adopt(entry)
		last_build_msec = _job.elapsed_msec
		geography_msec = _job.geography_msec
		raster_msec = _job.raster_msec
		builds += 1
	else: discarded += 1
	_pending_textures = {}
	_job = null

func _set_geography(material: ShaderMaterial, entry: Dictionary) -> void:
	material.set_shader_parameter("world_basin",entry.basin)
	material.set_shader_parameter("ocean_basins",entry.basin != null)
	material.set_shader_parameter("regional_chart",entry.basin != null and entry.stride >= OverviewMapJob.CHART_STRIDE)
	material.set_shader_parameter("wrapped_band",entry.wrapped)
	material.set_shader_parameter("fields",entry.fields)
	material.set_shader_parameter("map_contours",entry.contours)
	material.set_shader_parameter("cell_stride",float(entry.stride))

func _can_present(entry: Dictionary) -> bool:
	return not _previous.visible or _previous.texture == entry.fields or not _cover.intersects(_cells)

func _update_edges() -> void:
	_backdrop.visible = not _cover.encloses(_cells)
	var opacity = _coverage_weight(_cover,_stride)
	var edges = _exposed_edges(_cover)
	_material.set_shader_parameter("layer_opacity",opacity)
	_material.set_shader_parameter("exposed_edges",edges)
	if _backdrop.visible and _cells.has_area():
		# Only shade the atlas where it can contribute to the composite.
		# Leave the full feather under the detailed map, including corners.
		var clear = Vector4.ZERO
		if opacity == 1.0 and _cover.intersects(_cells):
			var pitch = get_global_transform_with_canvas().x.length()*WorldTypes.CELL_SIZE
			var pad = (edges*2.0).clamp(Vector4.ONE*(8.0/pitch),Vector4.ONE*(96.0/pitch))+Vector4.ONE
			var low = Vector2(_cover.position-_cells.position) + Vector2(pad.x,pad.y)
			var high = Vector2(_cover.end-_cells.position) - Vector2(pad.z,pad.w)
			clear = Vector4(low.x,low.y,high.x,high.y)/Vector4(_cells.size.x,_cells.size.y,_cells.size.x,_cells.size.y)
		_backdrop_material.set_shader_parameter("covered_uv",clear)

func _adopt(entry: Dictionary) -> void:
	# On a wheel reversal both sheets are already on screen. Swap their
	# weights instead of finishing the unwanted fade and starting over.
	var progress = 1.0 - _blend if _previous.texture == entry.fields else 0.0
	if _previous.visible: _finish_blend()
	# A jump to a disjoint viewport has no old on-screen pixels to blend.
	# Never cover a cached destination with the outgoing globe for a frame.
	if active and _overlapping_view and _display.texture and _cover.intersects(_cells) and _display.texture != entry.fields:
		if _coverage_weight(_cover,_stride) > 0.0 and (_stride != entry.stride or _covered_preview or _revision != entry.revision):
			_keep_previous(entry)
			if progress > 0.0:
				_blend = progress
				_advance_blend(0.0)
	_display.texture = entry.fields
	_set_geography(_material,entry)
	_material.set_shader_parameter("structures",entry.structures)
	_material.set_shader_parameter("architecture",entry.architecture)
	_material.set_shader_parameter("architecture_uv",entry.architecture_uv)
	_cover = entry.bounds
	_stride = entry.stride
	_revision = entry.revision
	_covered_preview = entry.get("preview",false)
	_material.set_shader_parameter("field_phase_native",Vector2(posmod(_cover.position.x,8192),posmod(_cover.position.y,8192)) * 8.0)
	_material.set_shader_parameter("geography_origin",Vector2(_cover.position+world.climate_offset))
	_material.set_shader_parameter("geography_size",Vector2(_cover.size))
	_display.scale = Vector2(_cover.size) * WorldTypes.CELL_SIZE / _display.texture.get_size()
	_display.position = Vector2(_cover.position - _origin) * WorldTypes.CELL_SIZE
	_update_edges()

func _new_job(cells: Rect2i, step: int, padded := false) -> OverviewMapJob:
	var job = OverviewMapJob.new()
	job.stride = step
	job.source = world.pages
	job.bounds = sample_bounds(cells,step)
	job.epoch = _epoch
	job.revision = _source_revision(step)
	job.streamed = world.is_ocean() and world.is_streamed()
	# Every regional sheet uses the same deep sea. Once it is on the
	# GPU, a zoom should never reread the evicted planet-wide depth page.
	job.needs_basin = _basin_texture == null
	job.wrapped = job.streamed and (step == OverviewMapJob.BAND_STRIDE or _eager and step >= WORLD_STEP)
	if job.streamed and not job.wrapped and step >= 2 and not padded:
		# The gateway sends complete pages. Keep their outer samples for
		# zooming instead of trimming them to the first camera rectangle.
		var page = MapPages.span(1 if step == 2 else step)
		var area = job.bounds.grow(OverviewMapJob.DETAIL_HALO) if step == 2 else job.bounds
		if step == 2 and _survey:
			# Until the atlas can cover the edges, leave room to pan a
			# page and zoom out one wheel step on the same island sheet.
			var margin = cells.size / 8 + Vector2i.ONE * page
			area = Rect2i(cells.position - margin, cells.size + 2 * margin)
		var first = Vector2i(WorldTypes.floor_div(area.position.x,page),WorldTypes.floor_div(area.position.y,page))
		var last = Vector2i(ceili(float(area.end.x)/page),ceili(float(area.end.y)/page))
		job.bounds = Rect2i(first*page,(last-first)*page)
	if job.wrapped:
		var size = OverviewMapJob.BAND_SIZE * (OverviewMapJob.BAND_STRIDE / step)
		job.bounds = Rect2i(-size/2,size).grow(1)
		job.bounds = Rect2i(job.bounds.position*step,job.bounds.size*step)
	job.island_survey = world.water_survey()
	# No chunk, structure, or sprite data is consumed by a regional raster.
	if job.streamed and step >= OverviewMapJob.CHART_STRIDE: return job
	# Workers may overlay chart records in their own index. The loaded
	# chunk data beneath it is immutable until a revision or replacement.
	job.chunks = {}
	var window = WorldTypes.chunk_footprint(job.bounds.grow(OverviewMapJob.DETAIL_HALO))
	for coords in world.chunks:
		if not window.has_point(coords): continue
		var chunk: WorldChunkData = world.chunks[coords]
		var data: Dictionary = _loaded_snapshot.get(coords, {})
		if data.is_empty() or data.source_id != chunk.get_instance_id() or data.source_revision != chunk.revision:
			data = {"terrain":chunk.terrain.duplicate(),"objects":chunk.objects.duplicate(),
				"source_id":chunk.get_instance_id(),"source_revision":chunk.revision}
			data.objects.make_read_only()
			data.make_read_only()
		job.chunks[coords] = data
	_loaded_snapshot = job.chunks.duplicate()
	job.map_records = world.map_summary.records.duplicate()
	return job

static func sample_stride(size: Vector2i) -> int:
	var step = 1
	while size.x > TARGET_SIZE.x * step or size.y > TARGET_SIZE.y * step: step *= 2
	return step

# Size the job and its readiness check from the same footprint. A small
# finite island stays in the map when a coastal camera looks out to sea.
func _map_area(cells: Rect2i, warm_size: Vector2i = Vector2i.ZERO) -> Rect2i:
	# A square slightly taller than the landscape target can still fit
	# the texture budget. Keep the whole coast available across a jump.
	if not world.is_ocean() and world.map_size * world.map_size <= TARGET_SIZE.x * TARGET_SIZE.y:
		return cells.merge(Rect2i(0,0,world.map_size,world.map_size))
	if warm_size != Vector2i.ZERO:
		var size = cells.size.max(warm_size)
		return Rect2i(cells.get_center() - size / 2,size)
	return cells

func _requested_stride(size: Vector2i) -> int:
	var step = sample_stride(size)
	if _charts.has(WORLD_STEP):
		# At 40 km the shader uses only global soundings and the shared
		# coast. A 128 m regional upload would draw the same map.
		if size.x >= 40000 and (step >= 128 or _stride == WORLD_STEP): return WORLD_STEP
		# Keep a 4% overlap between adjacent scales, smaller than a
		# wheel notch. Never delay the transition to native tree detail.
		if _stride >= 2 and step >= 2:
			var span = maxf(float(size.x)/TARGET_SIZE.x,float(size.y)/TARGET_SIZE.y)
			if span > 0.48*_stride and span <= 1.04*_stride: return _stride
	# While the global chart is in flight, cover the last regional zoom
	# with a double-size local sheet. Wider views share the existing job.
	if _eager and not _charts.has(WORLD_STEP) and step == WORLD_STEP: return WORLD_STEP / 2
	if _eager or _charts.has(WORLD_STEP): return mini(step,WORLD_STEP)
	return mini(step,OverviewMapJob.BAND_STRIDE) if world.is_streamed() else step

static func island_margin(size: Vector2i, step: int, overscan: Vector2i) -> Vector2i:
	var margin = (size/2).min(overscan)
	# Allow one guard block and one rounding block at each end. The same
	# view must fit the native sample budget at every camera alignment.
	var padding = 4*GUARD*step
	var max_height = MAX_RASTER_SAMPLES*step*step/(size.x+2*margin.x+padding)
	margin.y = clampi((max_height-padding-size.y)/2,0,margin.y)
	return margin

static func sample_bounds(cells: Rect2i, step: int) -> Rect2i:
	var block = GUARD * step
	var first = Vector2i(WorldTypes.floor_div(cells.position.x, block), WorldTypes.floor_div(cells.position.y, block)) * block - Vector2i.ONE * block
	var last = Vector2i(ceili(float(cells.end.x) / block), ceili(float(cells.end.y) / block)) * block + Vector2i.ONE * block
	return Rect2i(first, last - first)

func is_idle(cells: Rect2i = Rect2i()) -> bool:
	if world == null: return true
	if not cells.has_area(): cells = _cells
	cells = _map_area(cells)
	return _job == null and not _previous.visible and _sites.is_idle() and _matches(cells,_requested_stride(cells.size))

func stats() -> Dictionary:
	var architecture_bytes = 0
	for entry in _completed:
		architecture_bytes += int(entry.architecture_bytes)
	return {"blend":_blend,"builds": builds, "workers": int(_job != null)+int(_preview_job != null), "stride": _stride, "samples": Vector2i(_display.texture.get_size()) if _display.texture else Vector2i.ZERO,
		"regional_preview":_covered_preview,"preview_builds":preview_builds,"preview_msec":preview_msec,
		"last_build_msec": last_build_msec, "geography_msec": geography_msec, "raster_msec": raster_msec,
		"discarded": discarded, "cache_hits":cache_hits,"completed_views":_completed.size(),
		"architecture_bytes":architecture_bytes,"architecture_cache_limit":ARCHITECTURE_CACHE_BYTES,
		"map_pages":world.pages.stats() if world else {}}

func _exit_tree() -> void:
	if _survey:
		_survey.cancel()
		if _survey.task_id >= 0: WorkerThreadPool.wait_for_task_completion(_survey.task_id)
	if _preview_job:
		_preview_job.cancel()
		if _preview_job.task_id >= 0: WorkerThreadPool.wait_for_task_completion(_preview_job.task_id)
	if _job:
		_job.cancel()
		if _job.task_id >= 0: WorkerThreadPool.wait_for_task_completion(_job.task_id)

func has_image() -> bool:
	return _display.texture != null
