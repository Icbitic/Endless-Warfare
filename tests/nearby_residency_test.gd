extends SceneTree

# Travel through enough terrain to fill retention, without expanding the
# active working set; reuse GPU objects and protect real edits on a return.
var failures = 0
var view: SubViewport
var renderer: WorldRenderer

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("NEARBY_RESIDENCY: " + message)

func _initialize() -> void: call_deferred("_run")

func focus(cell: Vector2i) -> void:
	var zoom = float(view.size.x) / (60.0 * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * .5 - Vector2(cell * WorldTypes.CELL_SIZE) * zoom

func settle() -> void:
	var began = Time.get_ticks_msec()
	while Time.get_ticks_msec()-began < 20000:
		await process_frame
		if renderer.is_idle(): return
	check(false,"rendering did not settle")

func _run() -> void:
	Engine.max_fps = 120
	view = SubViewport.new()
	view.size = Vector2i(1280,800)
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	view.add_child(renderer)
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	var world = WorldData.new(1024,99)
	check(renderer.max_cached_chunks == 384 and renderer.max_active_chunks == 96,"retention grows independently of active admission")
	focus(Vector2i(512,512))
	renderer.bind_world(world)
	await settle()
	var original = {}
	var area = renderer.interest.view
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			var coords = Vector2i(x,y)
			original[coords] = renderer._foliage_pass.chunks[coords].node.get_instance_id()
	# Visit disjoint 4x4 working sets so this exercises retention even when
	# the camera no longer builds a full cache of speculative meshes per stop.
	for y in [512,672,832]:
		for x in [512,672,832,352,192]:
			if x == 512 and y == 512: continue
			focus(Vector2i(x,y))
			await settle()
			check(renderer._cache.size() <= renderer.max_cached_chunks,"travel respects the existing mesh limit")
			check(renderer.interest.meshes.size() <= renderer.max_active_chunks and renderer.active_chunks.size() <= renderer.max_active_chunks,"retention never expands live jobs or contributors")
	check(renderer.stats().resident > 192,"long travel retains more chunks than the previous cache limit")
	var retained = renderer.stats().resident
	renderer.max_cached_chunks = 512
	renderer._update_visible_chunks()
	check(renderer.interest.meshes.size() <= 72,"raising retention keeps ordinary prefetch unchanged")
	renderer.max_cached_chunks = 384
	for coords in original:
		check(renderer._cache.has(coords),"recent visible chunks survive speculative cache churn")
	focus(Vector2i(512,512))
	for _i in range(2): await process_frame
	for coords in original:
		check(renderer._foliage_pass.chunks.has(coords) and renderer._foliage_pass.chunks[coords].node.get_instance_id() == original[coords],"returning reuses the original GPU chunk")
		check(renderer._foliage_pass._chunk_reveal.get(coords,0.0) == 1.0,"reused chunks do not repeat the upload reveal")
	await settle()
	# Retention must not suppress an authoritative edit of a resident chunk.
	world.set_cell(512,512,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.LAND)
	await settle()
	check(renderer.rendered_tile(Vector2i(512,512),WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.LAND,"retained chunks rebuild after actual edits")
	check(renderer._cache.size() <= renderer.max_cached_chunks,"editing retains bounded residency")
	check(renderer.stats().estimated_cache_bytes > 0,"residency accounts for payload memory")
	# A low byte budget must release inactive resources, never the live view.
	var active_ids = {}
	for coords in renderer.active_chunks:
		active_ids[coords] = renderer._foliage_pass.chunks[coords].node.get_instance_id()
	renderer.max_cached_megabytes = 1
	renderer._evict()
	check(renderer.stats().resident < retained and renderer.stats().dormant == 0,"memory pressure evicts dormant payload first")
	for coords in active_ids:
		check(renderer._foliage_pass.chunks[coords].node.get_instance_id() == active_ids[coords],"memory pressure preserves active shadow and reflection contributors")
	view.queue_free()
	await process_frame
	print("NEARBY_RESIDENCY_RESULT: ","PASS" if failures == 0 else "FAIL","; failures=",failures)
	quit(int(failures>0))
