extends SceneTree

# Review transport only: every frame comes from the production WorldRenderer.
const DEFAULT_PORT = 18781
const PLAYBACK_INTERVAL_USEC = 16667
const MAX_READBACKS = 3
var port = DEFAULT_PORT
const Weather = preload("res://game_world/rendering/world_weather.gd")
var listener = TCPServer.new()
var clients: Array[WebSocketPeer] = []
# One latest camera per tab, in arrival order, sharing one native viewport.
var pending: Dictionary[WebSocketPeer, Dictionary] = {}
var ready = false
var view: SubViewport
var renderer: WorldRenderer
var default_island: Dictionary
var ocean: WorldData
var ocean_focus: Vector2i
var ocean_task = -1
var ocean_batch: Dictionary = {}
var ocean_interest = -1
var biome_islands: Dictionary = {}
var preview_location = "legacy"
var preview_scene = ""
var preview_details = true
var preview_island_objects = true
var preview_optimized = true
var preview_roofs = true
var reference: Vector3
var current: Dictionary = {}
var current_started = 0
var first_coverage = -1.0
var published = false
var active_request = false
var host_marker := ""
var host_check_at := 0
var last_capture = 0
var next_draw_request = 0
var stream_started = 0
var frame_clock = 0.0
var readbacks = 0
var async_readback = true
var frame_sequence = 0
var requested_frame = -1
var presentation_drawn = false

func _initialize() -> void: call_deferred("_start")

func _start() -> void:
	var args = OS.get_cmdline_user_args()
	if not args.is_empty(): port = int(args[0])
	if args.size() == 2: host_marker = args[1]
	DirAccess.make_dir_recursive_absolute("res://builds/preview")
	# Poll twice per production frame so transport scheduling does not depend
	# on the hidden window's refresh clock.
	Engine.max_fps = 120
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# The review loop schedules exactly one native draw when it can use it.
	RenderingServer.render_loop_enabled = false
	view = SubViewport.new()
	view.size = Vector2i(1600, 1000)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * 0.016
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.set_process(false)
	view.add_child(renderer)
	renderer.set_presentation_parameter("animation_time", 0.0)
	reference = renderer._foliage_pass.sun.global_basis.z.normalized()
	default_island = _island_views(IslandFixture.woodland_ruin())
	var profile = TerrainGenerationProfile.new()
	ocean = WorldData.new(0, 99)
	ocean.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(),
		"start": [0, 0], "streaming": ProceduralTerrain.descriptor()}
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, 99, profile)
	var recipe: Dictionary = arch.islands[0]
	for entry in arch.islands:
		if entry.bounds.get_area() > recipe.bounds.get_area(): recipe = entry
	ocean_focus = recipe.bounds.get_center()
	var error = listener.listen(port, "127.0.0.1")
	if error != OK:
		push_error("Cannot host landscape preview: " + error_string(error))
		quit(1)
		return
	ready = true
	RenderingServer.frame_post_draw.connect(_after_draw)
	FileAccess.open("res://builds/preview/server.json", FileAccess.WRITE).store_string(JSON.stringify({"pid": OS.get_process_id(), "port": port, "ready": true}))
	print("WORLD_PREVIEW_READY ws://127.0.0.1:", port)

func _without_roofs(source: WorldData) -> WorldData:
	var copy = WorldData.new(source.map_size,source.world_seed,source.content)
	copy.climate_enabled = source.climate_enabled
	copy.climate_offset = source.climate_offset
	copy.climate_seed = source.climate_seed
	copy.generation_info = source.generation_info.duplicate(true)
	for coords: Vector2i in source.chunks:
		var original: WorldChunkData = source.chunks[coords]
		var chunk = WorldChunkData.new()
		chunk.terrain = original.terrain
		chunk.elevation = original.elevation
		chunk.landform_height = original.landform_height
		chunk.water_bodies = original.water_bodies
		for key: Vector3i in original.objects:
			if key.z != WorldTypes.Layer.ROOF: chunk.objects[key] = original.objects[key]
		copy.chunks[coords] = chunk
	return copy

func _island_views(feature: Dictionary) -> Dictionary:
	# Keep the landmark tied to the selected site, including on other coasts.
	var bounds: Rect2i = feature.report.ruins.front().bounds
	var world: WorldData = feature.world
	# Frame the pond and its bank on the generated island. An old fixed
	# coordinate can be dry ground after a coastline or habitat change.
	var pond = Vector2i.ONE * (world.map_size / 2)
	var most_water = 0
	for coords: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		var water = chunk.water_bodies.count(WorldTypes.WaterBody.POND)
		if water > most_water:
			most_water = water
			pond = world.chunk_rect(coords).get_center()
	return {"world":world, "cutaway":_without_roofs(world), "landmark":bounds.get_center(), "pond":pond}

func _island_at(latitude: float, longitude: float) -> Dictionary:
	# Climate is geographical, not tied to the camera's chosen viewpoint.
	# Repeated visits reuse the complete, immutable production island data.
	var key = "%0.2f/%0.2f" % [latitude,longitude]
	if not biome_islands.has(key):
		var feature = IslandFixture.create_biome(99,latitude,longitude)
		biome_islands[key] = _island_views(feature)
		# Review transport has bounded fixture residency too.
		if biome_islands.size() > 12: biome_islands.erase(biome_islands.keys()[0])
	return biome_islands[key]

# A pending Metal readback completes on a later frame. Closing the
# renderer while drawing is suspended can strand the render thread.
func _close_preview() -> void:
	ready = false
	listener.stop()
	if active_request: _finish_request()
	RenderingServer.render_loop_enabled = true
	while readbacks > 0: await process_frame
	quit()

func _process(_delta: float) -> bool:
	if not ready: return false
	if not host_marker.is_empty() and Time.get_ticks_msec() >= host_check_at:
		host_check_at = Time.get_ticks_msec() + 500
		var modified = FileAccess.get_modified_time(host_marker) if FileAccess.file_exists(host_marker) else 0
		if modified == 0 or Time.get_unix_time_from_system() - modified > 120.0:
			_close_preview()
			return false
	if listener.is_connection_available():
		var socket = WebSocketPeer.new()
		socket.outbound_buffer_size = 8 * 1024 * 1024
		if socket.accept_stream(listener.take_connection()) == OK: clients.append(socket)
	for i in range(clients.size() - 1, -1, -1):
		var socket = clients[i]
		socket.poll()
		var state = socket.get_ready_state()
		if state == WebSocketPeer.STATE_CLOSING or state == WebSocketPeer.STATE_CLOSED:
			pending.erase(socket)
			if current.get("peer") == socket:
				if active_request: _finish_request()
				current = {}
			if state == WebSocketPeer.STATE_CLOSED: clients.remove_at(i)
			continue
		while socket.get_ready_state() == WebSocketPeer.STATE_OPEN and socket.get_available_packet_count() > 0:
			var packet = socket.get_packet()
			if packet.size() > 4096: continue
			var value = JSON.parse_string(packet.get_string_from_utf8())
			if value is Dictionary:
				value.peer = socket
				pending[socket] = value
	# Finish composing one frame before taking the latest pan. Otherwise
	# continuous input can discard every draw before it reaches the browser.
	# A different tab waits for a settled frame before taking the viewport.
	if not pending.is_empty() and (not active_request or stream_started > 0
			or (published and pending.size() == 1 and pending.has(current.peer))):
		var peer: WebSocketPeer = pending.keys()[0]
		var request: Dictionary = pending[peer]
		pending.erase(peer)
		_apply_request(request)
	if ocean_task >= 0 or (active_request and preview_scene == "ocean" and not renderer.overview_active):
		_stream_ocean()
	var now = Time.get_ticks_usec()
	var interval = PLAYBACK_INTERVAL_USEC if stream_started > 0 else 16000
	var readback_ready = stream_started == 0 or not async_readback or readbacks < MAX_READBACKS
	if active_request and readback_ready and now >= next_draw_request:
		# Missed deadlines drop frames instead of queuing a burst of old views.
		next_draw_request = maxi(now, next_draw_request + interval)
		if stream_started > 0:
			frame_clock = current.clock + (now - stream_started) / 1000000.0
			renderer.set_presentation_parameter("animation_time", frame_clock)
		_draw_preview.call_deferred()
	return false

func _draw_preview() -> void:
	if active_request: RenderingServer.force_draw(false,root.get_process_delta_time())

# The offline preview has no terrain server. Feed the renderer's own bounded
# demand from one local batch, dropping obsolete results after a fast pan.
func _stream_ocean() -> void:
	var detail = active_request and preview_scene == "ocean" and not renderer.overview_active
	var interest = renderer.interest
	if ocean_task >= 0:
		if not WorkerThreadPool.is_task_completed(ocean_task): return
		WorkerThreadPool.wait_for_task_completion(ocean_task)
		ocean_task = -1
		if detail:
			for coords in ocean_batch.chunks:
				if interest.terrain_set.has(coords) and not ocean.chunks.has(coords):
					ocean.install_chunk(coords,ocean_batch.chunks[coords])
		ocean_batch = {}
		ocean_interest = -1
	if not detail or ocean_interest == interest.revision: return
	ocean_interest = interest.revision
	var missing = Rect2i()
	for coords in interest.terrain:
		if ocean.chunks.has(coords): continue
		var rect = ocean.chunk_rect(coords)
		missing = missing.merge(rect) if missing.has_area() else rect
	if not missing.has_area(): return
	if ocean.chunks.size() + interest.terrain.size() > TerrainStream.MAX_CHUNKS:
		for coords in ocean.chunks.keys():
			if not interest.terrain_set.has(coords): ocean.unload_chunk(coords)
	var profile = TerrainGenerationProfile.from_dictionary(ocean.generation_info.profile)
	var seed_value = ocean.world_seed
	var content = ocean.content
	var batch = ocean_batch
	ocean_task = WorkerThreadPool.add_task(func():
		batch.chunks = OceanTerrain.generate_area(missing,seed_value,profile,content).chunks
	,true,"Preview selected map detail")

func _finalize() -> void:
	if ocean_task >= 0: WorkerThreadPool.wait_for_task_completion(ocean_task)

func _apply_request(request: Dictionary) -> void:
	# Screen-sized interactive frames keep readback and local transfer bounded.
	# Direct capture clients retain their original 1600 × 1000 output.
	var frame_width = clampi(int(request.get("frame_width", 1600)), 640, 1600)
	frame_width = frame_width / 8 * 8
	var frame_size = Vector2i(frame_width, frame_width * 5 / 8)
	if view.size != frame_size: view.size = frame_size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	renderer._foliage_pass.stable_zoom_sampling = bool(request.get("stable_shadows", true))
	renderer.cloud_scale = clampf(float(request.get("cloud_scale",768.0)),128.0,1536.0)
	renderer.cloud_spacing = 128
	renderer.cloud_height = 320.0
	renderer.cloud_speed = float(request.get("cloud_speed",12.0))
	renderer.cloud_coverage = clampf(float(request.get("coverage",0.42)),0.0,1.0)
	renderer.cloud_shadows = bool(request.get("clouds",true))
	renderer.volumetric_lighting = false
	renderer.atmosphere_strength = clampf(float(request.get("haze",0.65)),0.0,1.5)
	renderer.environmental_animation = true
	var seconds = float(request.get("time", 0.0))
	seconds = maxf(seconds, 0.0) if is_finite(seconds) else 0.0
	frame_clock = seconds
	renderer._foliage_pass.water_reflection_pass.playback = bool(request.get("play", false))
	renderer._foliage_pass.water_reflection_pass.invalidate()
	renderer.set_presentation_parameter("animation_time", seconds)
	var scene = "ocean" if request.get("scene", "ocean") == "ocean" else "island"
	var width = clampf(float(request.get("width", 10000)),40.0 if scene == "ocean" else 16.0,float(WorldGeography.CIRCUMFERENCE) if scene == "ocean" else 10000.0)
	var zoom = float(view.size.x) / (width * WorldTypes.CELL_SIZE)
	var camera = str(request.get("camera", "island"))
	var cameras = {"island":Vector2i(187,210),"woodland":Vector2i(177,201),
		"beach":Vector2i(70,201),"meadow":Vector2i(192,197),
		"driftwood":Vector2i(152,252),"headland":Vector2i(200,158)}
	var focus = Vector2(ocean_focus if scene == "ocean" else cameras.get(camera,cameras.island))
	var longitude = clampf(float(request.get("longitude",0.0)),-180.0,180.0)
	var latitude = clampf(float(request.get("latitude",45.0)),-90.0,90.0)
	var climate = bool(request.get("climate",scene == "ocean"))
	var location = "%0.2f/%0.2f" % [latitude,longitude] if climate and scene == "island" else "legacy"
	var island = _island_at(latitude,longitude) if location != "legacy" else default_island
	if scene == "island" and camera == "ruins":
		focus = Vector2(island.landmark)
	if scene == "island" and camera == "pond":
		focus = Vector2(island.pond)
	if scene == "ocean" and request.has("longitude"):
		focus = Vector2(WorldGeography.cell_at(longitude,latitude))
	var pan_x = clampf(float(request.get("pan_x",0.0)),-1600000.0,1600000.0)
	var pan_y = clampf(float(request.get("pan_y",0.0)),-200000.0,200000.0)
	# At 1:1 a fractional capture would bake blended colours into the art.
	# Report the sampled centre so the browser can carry the remaining motion
	# at display resolution. Keep the normal area filter for wider views.
	if frame_width == width * WorldTypes.CELL_PIXELS:
		var pixel = 1.0 / WorldTypes.CELL_PIXELS
		pan_x = snappedf(pan_x,pixel)
		var phase_y = (frame_size.y % 2) * 0.5 * pixel
		pan_y = snappedf(pan_y - phase_y,pixel) + phase_y
	var origin = Vector2i.ZERO
	if scene == "ocean":
		# Wrap integer addresses and retain fractional drag motion locally.
		# Adding a long journey to a float32 Vector2 first loses close-up pixels.
		pan_y = clampf(pan_y,-WorldGeography.HALF_HEIGHT-focus.y,WorldGeography.HALF_HEIGHT-1-focus.y)
		var cell = WorldGeography.canonical(Vector2i(focus) + Vector2i(floori(pan_x),floori(pan_y)))
		origin = Vector2i(WorldTypes.floor_div(cell.x,4096),WorldTypes.floor_div(cell.y,4096))*4096
		focus = Vector2(cell-origin) + Vector2(pan_x-floor(pan_x),pan_y-floor(pan_y))
	else:
		focus += Vector2(pan_x,pan_y)
	renderer.scale = Vector2.ONE * zoom
	renderer.set_origin(origin)
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom
	var optimized: bool = request.get("optimized", true)
	var optimization_changed = optimized != preview_optimized
	renderer._visuals.mesh_objects.prop_batch.enabled = true
	renderer._visuals.mesh_objects.prop_batch.analytic_shadows = optimized
	renderer.set_presentation_parameter("lightloom_cached_receiving",optimized)
	renderer.set_presentation_parameter("cloud_cached_deformation",optimized)
	renderer.set_presentation_parameter("cloud_active_instance_filter",optimized)
	renderer.set_presentation_parameter("water_fast_paths",optimized)
	RenderingServer.environment_set_volumetric_fog_volume_size(64 if optimized else 128,128)
	preview_optimized = optimized
	if optimization_changed: renderer.refresh()
	var show_details: bool = request.get("details", true)
	var show_island_objects: bool = request.get("island_objects", true)
	var show_roofs = bool(request.get("roofs",true)) or scene == "ocean"
	var litter = clampi(int(request.get("litter",2)),0,3)
	if renderer.leaf_litter_level != litter: renderer.leaf_litter_level = litter
	if scene != preview_scene or location != preview_location or show_details != preview_details or show_island_objects != preview_island_objects or show_roofs != preview_roofs:
		ocean_interest = -1
		renderer._visuals.mesh_objects.details_enabled = show_details
		renderer._visuals.mesh_objects.island_details_enabled = show_island_objects
		renderer.bind_world(ocean if scene == "ocean" else (island.world if show_roofs else island.cutaway))
		preview_location = location
		preview_scene = scene
		preview_details = show_details
		preview_island_objects = show_island_objects
		preview_roofs = show_roofs
	if renderer.world.climate_enabled != climate:
		renderer.world.climate_enabled = climate
		renderer.environment.invalidate()
		renderer.refresh()
	renderer.environment.enabled = climate
	renderer.environment.fixed_days = -1.0 if bool(request.get("world_clock",false)) else clampf(float(request.get("world_day",0.0)),0.0,95.0)+clampf(float(request.get("world_hour",12.0)),0.0,24.0)/24.0
	# A temporary manual sun invalidates the shadow and relighting caches
	# before the climate controller can restore geographic lighting.
	if not climate:
		var azimuth = clampf(float(request.get("azimuth", 0.0)), 0.0, 360.0)
		var elevation = clampf(float(request.get("elevation", 39.8)), -45.0, 90.0)
		var angle = atan2(reference.z, reference.x) + deg_to_rad(azimuth)
		var up = deg_to_rad(elevation)
		renderer.sun_color = Color.from_string(str(request.get("colour", "ffffff")), Color.WHITE)
		renderer.sun_energy = clampf(float(request.get("energy", 1.0)), 0.0, 2.0)
		renderer.ambient_fill = clampf(float(request.get("ambient", 1.0)), 0.0, 2.0)
		renderer.set_solar_direction(Vector3(cos(angle)*cos(up),sin(up),sin(angle)*cos(up)))
	renderer.island_ground_enabled = bool(request.get("ground", true))
	renderer.water_reflections = bool(request.get("reflections",true))
	var weather_mode = str(request.get("weather","clear"))
	renderer.set_automatic_weather(climate and weather_mode == "auto")
	if weather_mode == "auto": weather_mode = "clear"
	var weather_from = str(request.get("weather_from",weather_mode))
	var weather_blend = clampf(float(request.get("weather_blend",1.0)),0.0,1.0)
	var sampled_weather = Weather.new()
	sampled_weather.select(weather_from,0.0)
	sampled_weather.select(weather_mode,1.0,clampf(float(request.get("weather_strength",1.0)),0.0,1.0))
	sampled_weather.advance(weather_blend)
	if sampled_weather.mode == "snowy" and request.has("snow_cover"):
		sampled_weather.values.snow_cover *= clampf(float(request.snow_cover),0.0,1.0) / float(Weather.PRESETS.snowy.snow_cover)
	if sampled_weather.mode == "snowy" and request.has("ice_cover"):
		sampled_weather.values.ice *= clampf(float(request.ice_cover),0.0,1.0) / float(Weather.PRESETS.snowy.ice)
	if not renderer.environment.automatic_weather and (renderer.weather.mode != sampled_weather.mode or renderer.weather.values != sampled_weather.values):
		renderer.weather_preset = sampled_weather.mode
		renderer.weather.mode = sampled_weather.mode
		renderer.weather.values = sampled_weather.values.duplicate()
		renderer.weather.elapsed = 1.0
		renderer.weather.duration = 0.0
		renderer.weather.revision += 1
		renderer.weather._trim_pending = weather_blend >= 1.0
		var reserve = renderer.cloud_coverage + maxf(sampled_weather.values.cloud + sampled_weather.values.softness * 0.5,sampled_weather._target.cloud + sampled_weather._target.softness * 0.5)
		renderer.set_presentation_parameter("cloud_cover_reserve",clampf(reserve,0.0,1.0))
		renderer.weather.apply()
		# Manual snow/ice controls still update the geographic surface state.
		renderer.environment.invalidate()
	# Apply a changed date/location before any work for this request observes
	# the light. Unchanged climate samples are cached across animation frames.
	renderer.environment.update(renderer)
	renderer.set_process(true)
	requested_frame = renderer.presentation_frame()
	presentation_drawn = false
	renderer._update_visible_chunks()
	current = request.duplicate()
	current.request_width = width
	current.scene = scene
	current.camera = camera
	current.roofs = show_roofs
	current.pan_x = pan_x
	current.pan_y = pan_y
	current.clock = seconds
	stream_started = 0
	next_draw_request = 0
	current_started = Time.get_ticks_usec()
	first_coverage = -1.0
	published = false
	active_request = true

func _after_draw() -> void:
	if not ready or not active_request: return
	if renderer.presentation_frame() <= requested_frame: return
	# The first fresh native draw updates the 3D texture. Compose that texture
	# into the outer review viewport before publishing or disabling either pass.
	if not presentation_drawn and renderer.overview_weight < 1.0:
		presentation_drawn = true
		return
	var stats = renderer.stats()
	if not stats.complete_coverage: return
	var now = Time.get_ticks_usec()
	if first_coverage < 0.0: first_coverage = (now-current_started)/1000.0
	var settled = renderer.is_idle()
	# A paused or hidden tab can stay connected indefinitely. Yield the
	# shared camera only when another request is actually waiting.
	var streaming = settled and current.get("play", false) and pending.is_empty()
	if published and not settled and now-last_capture < 100000: return
	var socket: WebSocketPeer = current.peer
	if socket.get_ready_state() != WebSocketPeer.STATE_OPEN: return
	# One lossless frame in flight. The local transport needs no image codec;
	# never queue old frames behind a slow reader or block camera input on PNG.
	if socket.get_current_outbound_buffered_amount() > 0: return
	var use_async = streaming and stream_started > 0 and async_readback
	if use_async and readbacks >= MAX_READBACKS: return
	frame_sequence += 1
	var report = {"id":current.get("id"),"frame_sequence":frame_sequence,"presentation_frame":renderer.presentation_frame(),"view_generation":current.get("view_generation",0),
		"content_generation":current.get("content_generation",0),"scene":current.scene,"camera":current.camera,
		"pan_x":current.pan_x,"pan_y":current.pan_y,
		"request_width":current.request_width,"width_cells":renderer.visible_cell_rect().size.x,
		"stage":"settled" if settled else ("transition" if renderer.is_transitioning() else "coverage"),
		"native_coverage_msec":first_coverage,"elapsed_msec":(Time.get_ticks_usec()-current_started)/1000.0,
		"settled_msec":(now-current_started)/1000.0 if settled else null,
		"stats":stats,"azimuth":current.get("azimuth",0.0),"elevation":current.get("elevation",39.8),"weather":renderer.weather.report(),
		"climate":renderer.environment.report if renderer.world.climate_enabled else {},
		"automatic_weather":renderer.environment.automatic_weather,
		"renderer":RenderingServer.get_current_rendering_method(),"cell_native":WorldTypes.CELL_PIXELS,"tree_canvases":renderer._visuals.mesh_objects.lightloom_entries.map(func(entry):return entry.bundle.manifest.native_size),"adaptive_tree_resolution":false,
		"volumetric_lighting":false,"dynamic_sun":true,"building_roof_shadows":current.roofs,"visible_roofs":false,"actual_bathymetry":current.scene == "ocean","water_reflections":renderer.water_reflections,
		"animation_time":frame_clock,
		"width":view.size.x,"height":view.size.y,"format":"rgba8","streaming":streaming,"async_readback":use_async,
		"coverage_complete":true,"local_renderer_only":true}
	var readback_started = Time.get_ticks_usec()
	if use_async:
		readbacks += 1
		RenderingServer.call_on_render_thread(_read_playback_frame.bind(view.get_texture().get_rid(), report, current_started, readback_started))
		return
	var image = view.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	if not _send_frame(socket, report, image.get_data(), readback_started): return
	published = true
	last_capture = Time.get_ticks_usec()
	if streaming:
		if stream_started == 0: stream_started = now
	elif settled:
		_finish_request()

func _read_playback_frame(texture: RID, report: Dictionary, request_started: int, started: int) -> void:
	var rd = RenderingServer.get_rendering_device()
	var rd_texture = RenderingServer.texture_get_rd_texture(texture)
	# A non-HDR review canvas is safe to send directly when its storage
	# already matches the browser's RGBA order.
	if rd and rd_texture.is_valid() and rd.texture_is_valid(rd_texture):
		var format = rd.texture_get_format(rd_texture)
		if (format.usage_bits & RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT) != 0 \
				and format.format in [RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB]:
			if rd.texture_get_data_async(rd_texture, 0, _playback_frame_ready.bind(report, request_started, started)) == OK:
				return
	_playback_frame_ready(PackedByteArray(), report, request_started, started)

func _playback_frame_ready(packet: PackedByteArray, report: Dictionary, request_started: int, started: int) -> void:
	_deliver_playback_frame.call_deferred(packet, report, request_started, started)

func _deliver_playback_frame(packet: PackedByteArray, report: Dictionary, request_started: int, started: int) -> void:
	readbacks -= 1
	if not active_request or request_started != current_started or stream_started == 0: return
	if packet.size() != int(report.width) * int(report.height) * 4:
		async_readback = false
		return
	var socket: WebSocketPeer = current.peer
	if socket.get_ready_state() == WebSocketPeer.STATE_OPEN and socket.get_current_outbound_buffered_amount() == 0:
		_send_frame(socket, report, packet, started)

func _send_frame(socket: WebSocketPeer, report: Dictionary, packet: PackedByteArray, started: int) -> bool:
	report.readback_msec = (Time.get_ticks_usec() - started) / 1000.0
	report.payload_bytes = packet.size()
	return socket.send_text(JSON.stringify(report)) == OK and socket.send(packet, WebSocketPeer.WRITE_MODE_BINARY) == OK

func _finish_request() -> void:
	active_request = false
	stream_started = 0
	renderer.set_process(false)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	renderer._foliage_pass.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	renderer._foliage_pass.water_reflection_pass.suspend()
	renderer._foliage_pass.clouds.render_target_update_mode = SubViewport.UPDATE_DISABLED
	# Several tabs may have sent input during this draw. Give the others
	# their turn before returning to the tab whose frame just completed.
	if pending.has(current.peer):
		var latest: Dictionary = pending[current.peer]
		pending.erase(current.peer)
		pending[current.peer] = latest
