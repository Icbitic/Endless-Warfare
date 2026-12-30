class_name LandscapeOverview
extends Node2D

const LightloomGeometry = preload("res://core/rendering/lightloom_tree_geometry.gd")

# A bounded, world-aligned landscape texture. Worker results contain data only;
# all textures, materials and scene changes stay on the client thread.
const TARGET_SIZE = Vector2i(640, 400)
const GUARD = 32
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
var _library: MeshObjectLibrary
var _visuals: TileVisuals
var _terrain_ink: Image
var _terrain_mask: Image
var _tree_ink: Array[Image] = []
var _tree_roots: Array[Vector2i] = []
var _tree_stamps: OverviewTreeLookup
var _crown_stamps: Array = []
var _tree_indices: Dictionary = {}
var _covered_individual = true
var _tree_lookup: Texture2D
var individual_trees = true
var _crowns_requested = false
var _covered_crowns = false
var allow_prewarm = true
var _loaded_snapshot: Dictionary = {}
var _completed: Array[Dictionary] = []
var _cache_revision = -1
var cache_hits = 0
const COMPLETED_LIMIT = 6
const TREE_LOOKUP_CACHE_BYTES = 64 * 1024 * 1024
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

func _advance_blend(delta: float) -> void:
	if not _previous.visible: return
	_blend = minf(1.0,_blend+minf(delta,0.05)/LandscapeTransition.BLEND_SECONDS)
	if _blend >= 1.0 or not active or not _previous_cover.intersects(_cells):
		_finish_blend()
		return
	_previous.position = Vector2(_previous_cover.position - _origin) * WorldTypes.CELL_SIZE
	_previous.material.set_shader_parameter("exposed_border",not _previous_cover.encloses(_cells))
	var weight = smoothstep(0.0,1.0,_blend)
	_previous.material.set_shader_parameter("layer_opacity",1.0-weight)
	if _material.get_shader_parameter("other_contours"):
		_material.set_shader_parameter("shore_mix",1.0-weight)
		_previous.material.set_shader_parameter("shore_mix",weight)

func _keep_previous(entry: Dictionary) -> void:
	_previous_cover = _cover
	_previous.texture = _display.texture
	_previous.scale = _display.scale
	_previous.position = _display.position
	# Share the textures. Only the outgoing transform and uniforms differ.
	_previous.material = _material.duplicate()
	_previous.material.set_shader_parameter("layer_opacity",1.0)
	_previous.material.set_shader_parameter("exposed_border",not _previous_cover.encloses(_cells))
	_previous.show()
	_blend = 0.0
	# Both paints trace the same interpolated sea level. Fading two already
	# inked maps would split the pen wherever their samples differ.
	if world.is_streamed() and _stride != entry.stride and mini(_stride,entry.stride) < OverviewMapJob.CHART_STRIDE:
		_share_coast(_material,_material.get_shader_parameter("map_contours"),_cover,_stride,_display.texture)
		_share_coast(_previous.material,entry.contours,entry.bounds,entry.stride,entry.fields)
		_material.set_shader_parameter("shore_mix",1.0)

func _share_coast(material: ShaderMaterial, contours: Texture2D, bounds: Rect2i, step: int, field: Texture2D) -> void:
	# The atlas uses a sparse coast survey and a 1×1 placeholder contour.
	var size = Vector2i(field.get_size()) * step
	# Wrapped charts include a single padding texel beyond the date line.
	var start = bounds.position if size == bounds.size else -size/2
	start += world.climate_offset
	material.set_shader_parameter("other_contours",contours)
	material.set_shader_parameter("other_chart",Vector4(start.x,start.y,size.x,size.y))

func configure(visuals: TileVisuals) -> void:
	_visuals = visuals
	_terrain_ink = visuals.texture.get_image()
	_terrain_mask = visuals.terrain_surface_mask.get_image()
	var library = visuals.mesh_objects
	_library = library
	for material in _materials():
		WaterVisuals.configure(material,visuals.water_noise)
	_material.set_shader_parameter("tree_scale", LightloomGeometry.DISPLAY_SCALE)
	_material.set_shader_parameter("crown_shadow_count",library.crown_shadows.count)
	_material.set_shader_parameter("crown_shadow_heights_native",library.crown_shadows.heights_native)
	_material.set_shader_parameter("crown_shadow_groups",library.crown_shadows.groups)
	_material.set_shader_parameter("roof_shadow_height",visuals.shadow_profile(WorldTypes.Tile.ROOF_PANEL).bounds(0).get_center().y)
	_material.set_shader_parameter("vegetation_noise", library.named_materials.grass.get_shader_parameter("vegetation_noise"))
	_tree_ink.clear()
	_tree_roots.clear()
	_tree_indices.clear()
	_crown_stamps.clear()
	for entry in library.lightloom_entries:
		_tree_indices[entry.bundle.id] = _tree_ink.size()
		_tree_ink.append(entry.bundle.material.get_shader_parameter("tree_art").get_image())
		_tree_roots.append(Vector2i(entry.bundle.manifest.root[0], entry.bundle.manifest.root[1]))
		_crown_stamps.append(entry.overview_crowns)
	_tree_stamps = OverviewTreeLookup.new(_tree_ink)
	if not _tree_ink.is_empty():
		_configure_tree_paint()

func set_environment_parameter(key: String, value: Variant) -> void:
	if key == "world_solar_days": _sites.days = value
	if key in ["world_ambient_tint","world_twilight","world_season","geographic_climate","climate_auto_weather","climate_sea_ice","climate_snow_drift","world_solar_days","climate_seed","environmental_animation", "animation_time", "wind_strength", "meadow_seed", "island_ground_enabled", "water_seed", "water_effects", "water_cell_pixels", "water_detail", "weather_rain", "weather_snow", "weather_snow_cover", "weather_ice", "weather_light"]:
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
	_tree_lookup = null
	_material.set_shader_parameter("tree_lookup",null)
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
	_survey = _new_job(Rect2i(),WORLD_STEP,false,false)
	_survey.start_survey()

func chart_progress() -> float:
	if not _eager or _charts.has(WORLD_STEP): return 1.0
	if not _survey or _survey.epoch != _epoch: return 0.0
	return _survey.chart_progress()*0.98

func sync(cells: Rect2i, origin: Vector2i, enabled: bool, toward: Vector3, tint: Color, energy: float, ambient: float, lighting: bool, view_width: float = 0.0, fallback_only: bool = false) -> void:
	var motion = cells.get_center()-_cells.get_center() if _cells.has_area() else Vector2i.ZERO
	var zooming_in = cells.size.x + 1 < _cells.size.x
	_overlapping_view = _cells.intersects(cells)
	if not _overlapping_view and _previous.visible: _finish_blend()
	_origin = origin
	_cells = cells
	_advance_blend(get_process_delta_time())
	var width = view_width if view_width > 0.0 else float(maxi(cells.size.x,cells.size.y))
	# A warm field contains both individual stamps and grouped crowns. Keep
	# the geography through the handoff, binding stamps only at close scale.
	var show_trees = width < LandscapeTransition.TREE_HANDOFF_END
	if show_trees != individual_trees:
		individual_trees = show_trees
		_material.set_shader_parameter("tree_lookup",_tree_lookup if individual_trees else _backdrop.texture)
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
	_crowns_requested = LandscapeTransition.crown_weight(cell_pixels,width) > 0.0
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
			material.set_shader_parameter("individual_trees",LandscapeTransition.tree_weight(cell_pixels,width))
			material.set_shader_parameter("crown_summary_weight",LandscapeTransition.crown_weight(cell_pixels,width))
		_backdrop_material.set_shader_parameter("field_phase_native",Vector2(posmod(cells.position.x,8192),posmod(cells.position.y,8192))*8.0)
		_backdrop_material.set_shader_parameter("backdrop_size_native",Vector2(cells.size)*8.0)
		_backdrop_material.set_shader_parameter("geography_origin",Vector2(cells.position+world.climate_offset))
		_backdrop_material.set_shader_parameter("geography_size",Vector2(cells.size))
	if _cover.has_area(): _display.position = Vector2(_cover.position - _origin) * WorldTypes.CELL_SIZE
	# Stop work for an abandoned destination even while a fallback is active.
	if _preview_job and not _preview_job.bounds.intersects(cells): _preview_job.cancel()
	if _job:
		var left_area = _job.stride != OverviewMapJob.BAND_STRIDE and not _job.bounds.intersects(cells)
		var target = _requested_stride(_map_area(cells).size)
		# Reversing a zoom can restore the exact displayed survey, even
		# after requesting a larger patch at the same sample spacing.
		var superseded = world.is_streamed() and _matches(cells,target,individual_trees,_crowns_requested)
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
	# A single newly visible cell must not replace an island with an
	# enlarged world texel. Keep the intersecting survey in world space.
	if enabled and _charts.has(WORLD_STEP):
		var band = _requested_stride(cells.size)
		var departed = not _cover.intersects(cells)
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
	_backdrop.visible = not _cover.encloses(cells)
	_material.set_shader_parameter("exposed_border",_backdrop.visible and _charts.has(WORLD_STEP))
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
	var required = requested if enabled else _map_area(cells,WARM_SIZE/2)
	var requested_individual = individual_trees or not enabled
	var requested_crowns = _crowns_requested or not enabled
	var step = _requested_stride(requested.size)
	# Keep the finished fallback steady while arriving chunks replace it.
	# A player actually viewing the map still gets live terrain revisions.
	if enabled and fallback_only and not _covered_preview and _stride == step and _cover.encloses(cells):
		return
	if _matches(required,step,requested_individual,requested_crowns):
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
	for entry in _completed:
		if entry.revision == _source_revision(step) and entry.stride == step and (not requested_individual or entry.individual) and (not requested_crowns or entry.crowns_requested) and entry.bounds.grow(-GUARD * step / 2).encloses(required):
			if not _can_present(entry): return
			_adopt(entry)
			cache_hits += 1
			return
	# At regional scales the first raster is already the final result.
	var regional = world.is_streamed() and step > 2
	if enabled and not regional and not has_coverage(cells) and _preview_job == null:
		# A cold island sheet may need over a hundred detail pages.
		# Show the adjacent coastal scale while those pages arrive.
		var cover_step = 4 if step == 2 and _survey else step
		_preview_job = _new_job(requested,cover_step,false,false)
		_preview_job.preview_only = true
		_preview_job.schedule(true)
	if not regional and _preview_job and not has_coverage(cells) and _job == null: return
	if _job:
		# Finishing a useful neighbouring scale is cheaper than repeatedly
		# throwing away geography as a smooth zoom crosses its padded bounds.
		return
	if _survey and _survey.stride == step: return
	# Retain the full viewport and borrow up to a quarter screen on the
	# leading edge. A quick drag should not outrun a newly requested sheet.
	if enabled and _overlapping_view and world.is_streamed() and step >= 4 and step < WORLD_STEP:
		var ahead = (motion * 24).clamp(-requested.size/4,requested.size/4)
		requested = requested.merge(Rect2i(requested.position+ahead,requested.size))
	_start_job(requested,step,requested_individual,requested_crowns)

# The chart depends only on the bound world seed and generation profile.
# Installing a local terrain chunk must not invalidate the entire world map.
func _source_revision(step: int) -> int:
	return 0 if step >= OverviewMapJob.CHART_STRIDE and world.is_streamed() else world.revision

func _matches(cells: Rect2i, step: int, trees: bool, crowns: bool) -> bool:
	return not _covered_preview and _stride == step and _revision == _source_revision(step) and (not trees or _covered_individual) and (not crowns or _covered_crowns) and _cover.grow(-GUARD * step / 2).encloses(cells)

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
	var sources = {
		"trees":job.tree_lookup, "crowns":job.crown_summary, "architecture":job.architecture,
		"roof_coverage":job.roof_coverage, "surface":job.surface, "surface_mask":job.surface_mask,
		"fields":job.image, "contours":job.contours, "structures":job.structures, "pigments":job.ground_pigments, "normals":job.ground_normals,
	}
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
		"individual":job.individual_trees, "preview":job.preview_only, "crowns_requested":job.crowns_requested,
		"wrapped":job.wrapped,
		"surface_uv":job.surface_uv, "tree_grid":job.tree_grid, "crown_uv":job.crown_summary_uv, "architecture_uv":job.architecture_uv,
		"tree_bytes":job.tree_lookup.get_data_size()+job.crown_summary.get_data_size(),
		"architecture_bytes":job.architecture.get_data_size()+job.roof_coverage.get_data_size(),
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
		if entry.revision == _source_revision(entry.stride) and entry.tree_bytes <= TREE_LOOKUP_CACHE_BYTES and entry.architecture_bytes <= ARCHITECTURE_CACHE_BYTES:
			_completed.push_front(entry)
		var bytes = 0
		var architecture_bytes = 0
		for cached in _completed:
			bytes += cached.tree_bytes
			architecture_bytes += cached.architecture_bytes
		while not _completed.is_empty() and (_completed.size() > COMPLETED_LIMIT or bytes > TREE_LOOKUP_CACHE_BYTES or architecture_bytes > ARCHITECTURE_CACHE_BYTES):
			bytes -= int(_completed.back().tree_bytes)
			architecture_bytes -= int(_completed.back().architecture_bytes)
			_completed.pop_back()
		# An older revision remains useful coverage while the fresh snapshot is
		# being built. It is never considered idle/current after an actual edit.
		# A wheel reversal can finish an obsolete level after its replacement.
		# Cache it, but only present a result that brings the view closer to target.
		var goal = _requested_stride(_map_area(_cells).size)
		var useful = entry.stride == goal or (not _charts.has(WORLD_STEP) and entry.stride > mini(goal,_stride) and entry.stride < maxi(goal,_stride))
		if entry.bounds.encloses(_cells) and (useful or not _cover.intersects(_cells)):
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

func _adopt(entry: Dictionary) -> void:
	# On a wheel reversal both sheets are already on screen. Swap their
	# weights instead of finishing the unwanted fade and starting over.
	var progress = 1.0 - _blend if _previous.texture == entry.fields else 0.0
	if _previous.visible: _finish_blend()
	# A jump to a disjoint viewport has no old on-screen pixels to blend.
	# Never cover a cached destination with the outgoing globe for a frame.
	if active and _overlapping_view and _display.texture and _cover.intersects(_cells) and _display.texture != entry.fields:
		if _stride != entry.stride or _covered_preview or _revision != entry.revision:
			_keep_previous(entry)
			if progress > 0.0:
				_blend = progress
				_advance_blend(0.0)
	_display.texture = entry.fields
	_set_geography(_material,entry)
	_backdrop.hide()
	_material.set_shader_parameter("exposed_border",false)
	_material.set_shader_parameter("structures",entry.structures)
	_material.set_shader_parameter("ground_pigments",entry.pigments)
	_material.set_shader_parameter("ground_normals",entry.normals)
	_material.set_shader_parameter("native_surface",entry.surface)
	_material.set_shader_parameter("surface_uv",entry.surface_uv)
	_material.set_shader_parameter("native_surface_mask",entry.surface_mask)
	_material.set_shader_parameter("architecture",entry.architecture)
	_material.set_shader_parameter("roof_coverage",entry.roof_coverage)
	_material.set_shader_parameter("architecture_uv",entry.architecture_uv)
	_tree_lookup = entry.trees
	_material.set_shader_parameter("tree_lookup",_tree_lookup if individual_trees else _backdrop.texture)
	_material.set_shader_parameter("tree_grid",entry.tree_grid)
	_material.set_shader_parameter("crown_summary",entry.crowns)
	_material.set_shader_parameter("crown_summary_uv",entry.crown_uv)
	_cover = entry.bounds
	_stride = entry.stride
	_revision = entry.revision
	_covered_individual = entry.individual
	_covered_crowns = entry.crowns_requested
	_covered_preview = entry.get("preview",false)
	_material.set_shader_parameter("field_phase_native",Vector2(posmod(_cover.position.x,8192),posmod(_cover.position.y,8192)) * 8.0)
	_material.set_shader_parameter("geography_origin",Vector2(_cover.position+world.climate_offset))
	_material.set_shader_parameter("geography_size",Vector2(_cover.size))
	_display.scale = Vector2(_cover.size) * WorldTypes.CELL_SIZE / _display.texture.get_size()
	_display.position = Vector2(_cover.position - _origin) * WorldTypes.CELL_SIZE

func _start_job(cells: Rect2i, step: int, trees: bool, crowns: bool) -> void:
	_job = _new_job(cells,step,trees,crowns)
	_job.schedule()

func _new_job(cells: Rect2i, step: int, trees: bool, crowns: bool) -> OverviewMapJob:
	var job = OverviewMapJob.new()
	job.stride = step
	job.source = world.pages
	job.bounds = sample_bounds(cells,step)
	job.epoch = _epoch
	job.revision = _source_revision(step)
	job.known_identity = str(world.get_instance_id()) + ":" + str(world.revision)
	job.seed_value = world.world_seed
	job.streamed = world.is_ocean() and world.is_streamed()
	# Every regional sheet uses the same deep sea. Once it is on the
	# GPU, a zoom should never reread the evicted planet-wide depth page.
	job.needs_basin = _basin_texture == null
	job.wrapped = job.streamed and (step == OverviewMapJob.BAND_STRIDE or _eager and step >= WORLD_STEP)
	if job.streamed and not job.wrapped and step >= 2 and not trees and not crowns:
		# The gateway sends complete pages. Keep their outer samples for
		# zooming instead of trimming them to the first camera rectangle.
		var page = MapPages.span(1 if step == 2 else step)
		var area = job.bounds.grow(48) if step == 2 else job.bounds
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
	job.climate = world.climate_enabled
	job.climate_offset = world.climate_offset
	job.climate_seed = world.climate_seed
	job.finite_size = world.map_size
	job.island_survey = world.water_survey()
	job.individual_trees = trees
	job.crowns_requested = crowns
	# No chunk, structure, or sprite data is consumed by a regional raster.
	if job.streamed and step >= OverviewMapJob.CHART_STRIDE: return job
	# Workers may overlay chart records in their own index. The loaded
	# chunk data beneath it is immutable until a revision or replacement.
	job.chunks = {}
	var window = WorldTypes.chunk_footprint(job.bounds.grow(48))
	for coords in world.chunks:
		if not window.has_point(coords): continue
		var chunk: WorldChunkData = world.chunks[coords]
		var data: Dictionary = _loaded_snapshot.get(coords, {})
		if data.is_empty() or data.source_id != chunk.get_instance_id() or data.source_revision != chunk.revision:
			data = {"terrain":chunk.terrain.duplicate(),"objects":chunk.objects.duplicate(),"elevation":chunk.elevation.duplicate(),
				"settlement":chunk.settlement.duplicate(), "water_bodies":chunk.water_bodies.duplicate(),"landform_height":chunk.landform_height.duplicate(),
				"source_id":chunk.get_instance_id(),"source_revision":chunk.revision}
			data.objects.make_read_only()
			data.make_read_only()
		job.chunks[coords] = data
	_loaded_snapshot = job.chunks.duplicate()
	job.visuals = _visuals
	job.terrain_ink = _terrain_ink
	job.terrain_mask = _terrain_mask
	job.map_records = world.map_summary.records.duplicate()
	job.tree_roots = _tree_roots
	job.tree_indices = _tree_indices
	if _library != null: job.crown_shadow_heights = _library.crown_shadows.heights_native
	if not _tree_ink.is_empty():
		job.tree_families = _library.presets
		job.tree_preset = _library.presets["woodland:tree"]
	job.tree_stamps = _tree_stamps
	job.crown_stamps = _crown_stamps
	return job

func _configure_tree_paint() -> void:
	# Both the label atlas and its ambient fill depend only on sprite ink.
	# Panning, sunlight and zoom changes need no repaints or texture readback.
	var colours = _tree_stamps.palette
	var palette = Image.create(512,ceili(colours.size()/256.0),false,Image.FORMAT_RGBA8)
	for i in range(colours.size()):
		palette.set_pixel(i%256,i/256,colours[i])
		palette.set_pixel(256+i%256,i/256,_tree_fill(colours[i]))
	_material.set_shader_parameter("tree_palette", ImageTexture.create_from_image(palette))
	var slot_size = Vector2i.ZERO
	for art in _tree_ink:
		slot_size = Vector2i(maxi(slot_size.x, art.get_width()), maxi(slot_size.y, art.get_height()))
	var paint = Image.create(slot_size.x, slot_size.y * _tree_ink.size(), false, Image.FORMAT_RGBA8)
	_material.set_shader_parameter("tree_native_stride",slot_size.y)
	var canopy_sum = [Vector3.ZERO,Vector3.ZERO]
	var ambient_sum = [Vector3.ZERO,Vector3.ZERO]
	var counts = [0,0]
	var colour_moment = Vector3.ZERO
	var ambient_moment = Vector3.ZERO
	var luminance_sum = 0.0
	var luminance_square = 0.0
	for i in range(_tree_ink.size()):
		var crown = _tree_ink[i]
		paint.blit_rect(crown, Rect2i(Vector2i.ZERO,crown.get_size()),Vector2i(0,i*slot_size.y))
		for y in range(0,crown.get_height(),4):
			for x in range(0,crown.get_width(),4):
				var colour = crown.get_pixel(x,y)
				if colour.a < 0.5 or colour.g <= colour.r * 0.95 or colour.g <= colour.b * 1.15: continue
				var base = _tree_fill(colour)
				# Stable reference-ink groups, not a threshold on moving light.
				# The same pixels contribute throughout a sun orbit.
				var band = int(colour.g > 0.55)
				var linear = colour.srgb_to_linear()
				var fill = base.srgb_to_linear()
				canopy_sum[band] += Vector3(linear.r,linear.g,linear.b)
				ambient_sum[band] += Vector3(fill.r,fill.g,fill.b)
				var rgb = Vector3(linear.r,linear.g,linear.b)
				var light = rgb.dot(Vector3(0.2126,0.7152,0.0722))
				colour_moment += rgb*light
				ambient_moment += Vector3(fill.r,fill.g,fill.b)*light
				luminance_sum += light
				luminance_square += light*light
				counts[band] += 1
	var count = maxi(1,counts[0]+counts[1])
	var fraction = float(counts[1])/count
	var mean = (canopy_sum[0]+canopy_sum[1])/count
	var mean_ambient = (ambient_sum[0]+ambient_sum[1])/count
	var mean_light = luminance_sum/count
	var deviation = sqrt(maxf(0.0,luminance_square/count-mean_light*mean_light))
	# Fixed sample positions and continuous moments keep a moving sun stable.
	# Canonical-source light/dark buckets could converge to the same colour
	# under another direction, flattening every stand into meadow-coloured ink.
	# Preserve the exact mean while retaining the current keys' tonal range.
	var spread = (colour_moment/count-mean*mean_light)/maxf(0.0001,deviation)*1.6
	var ambient_spread = (ambient_moment/count-mean_ambient*mean_light)/maxf(0.0001,deviation)*1.6
	for band in range(2):
		var suffix = "low" if band == 0 else "high"
		var offset = float(band)-fraction
		_material.set_shader_parameter("canopy_"+suffix,(mean+spread*offset).clamp(Vector3.ZERO,Vector3.ONE))
		_material.set_shader_parameter("canopy_ambient_"+suffix,(mean_ambient+ambient_spread*offset).clamp(Vector3.ZERO,Vector3.ONE))
	_material.set_shader_parameter("canopy_high_fraction",fraction)
	_material.set_shader_parameter("tree_colours", ImageTexture.create_from_image(paint))

static func _tree_fill(colour: Color) -> Color:
	return (colour.srgb_to_linear() * Color(0.19, 0.23, 0.28)).linear_to_srgb()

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

static func sample_bounds(cells: Rect2i, step: int) -> Rect2i:
	var block = GUARD * step
	var first = Vector2i(WorldTypes.floor_div(cells.position.x, block), WorldTypes.floor_div(cells.position.y, block)) * block - Vector2i.ONE * block
	var last = Vector2i(ceili(float(cells.end.x) / block), ceili(float(cells.end.y) / block)) * block + Vector2i.ONE * block
	return Rect2i(first, last - first)

func is_idle(cells: Rect2i = Rect2i()) -> bool:
	if world == null: return true
	if not cells.has_area(): cells = _cells
	cells = _map_area(cells)
	return _job == null and not _previous.visible and _sites.is_idle() and _matches(cells,_requested_stride(cells.size),individual_trees,_crowns_requested)

func stats() -> Dictionary:
	var tree_bytes = 0
	var architecture_bytes = 0
	for entry in _completed:
		tree_bytes += int(entry.tree_bytes)
		architecture_bytes += int(entry.architecture_bytes)
	return {"blend":_blend,"builds": builds, "workers": int(_job != null)+int(_preview_job != null), "stride": _stride, "samples": Vector2i(_display.texture.get_size()) if _display.texture else Vector2i.ZERO,
		"regional_preview":_covered_preview,"preview_builds":preview_builds,"preview_msec":preview_msec,
		"last_build_msec": last_build_msec, "geography_msec": geography_msec, "raster_msec": raster_msec,
		"discarded": discarded, "cache_hits":cache_hits,"completed_views":_completed.size(),"individual_trees": individual_trees,
		"tree_lookup_bytes":tree_bytes,"tree_lookup_cache_limit":TREE_LOOKUP_CACHE_BYTES,
		"architecture_bytes":architecture_bytes,"architecture_cache_limit":ARCHITECTURE_CACHE_BYTES,
		"surface_cache":OverviewSurface._cache.stats(),"map_pages":world.pages.stats() if world else {}}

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
