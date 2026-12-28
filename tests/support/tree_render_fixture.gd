extends SceneTree

# Shared production-renderer fixture for ambient/contact verification.
const RenderFixture = preload("res://tests/support/render_fixture.gd")
const ORIGIN = Vector2i(16, 16)
var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var sites: Array[Vector2i] = [Vector2i(16, 20), Vector2i(46, 20), Vector2i(16, 48), Vector2i(46, 48)]
var anchors: Array[Vector2i] = []
var supports: Array[Rect2i] = []
var directory: String

func _initialize() -> void: call_deferred("_run")
func _run() -> void: pass

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("TREE_RENDER_FIXTURE: " + message)

func capture(debug: int = 1) -> Image:
	renderer.set_presentation_parameter("environment_debug", debug)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	return viewport.get_texture().get_image()

func drawings_visible(value: bool) -> void:
	for entry in renderer._foliage_pass.chunks.values():
		for view in entry.tree_paint: view.visible = value
		for view in entry.live_trees: view.visible = value

func setup_fixture() -> bool:
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "res://builds/validation/contact_occlusion_test"
	DirAccess.make_dir_recursive_absolute(directory)
	var world = WorldData.new(96, 29)
	world.notifications_enabled = false
	for y in range(96):
		for x in range(96): world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	for site in sites: world.set_cell(site.x, site.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	viewport = SubViewport.new()
	viewport.size = Vector2i(544, 544)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.position = Vector2(ORIGIN)
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	renderer.procedural_grass = false
	renderer.water_effects = false
	viewport.add_child(renderer)
	renderer.bind_world(world)
	RenderFixture.isolate_authored_objects(renderer)
	for site in sites:
		var owner = WorldData.chunk_at(site)
		var field = ContactOcclusion.build(world.capture_region(owner),owner,renderer._visuals)
		var local = (site-owner*WorldTypes.CHUNK_SIZE)*WorldTypes.CELL_SIZE + Vector2i(4,8)
		var support = Rect2i()
		var maximum = 0
		var anchor = Vector2i.ZERO
		for y in range(local.y-8,local.y+8):
			for x in range(local.x-8,local.x+8):
				var sample = field[(y+1)*ContactOcclusion.FIELD_SIZE+x+1]
				if sample == 0: continue
				var point = ORIGIN + owner*WorldTypes.CHUNK_SIZE*WorldTypes.CELL_SIZE + Vector2i(x,y)
				var texel = Rect2i(point,Vector2i.ONE)
				support = support.merge(texel) if support.has_area() else texel
				if sample > maximum:
					maximum = sample
					anchor = point
		check(maximum > 0, "each planted root has a transformed contact footprint")
		anchors.append(anchor)
		supports.append(support.grow(1))
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(), "contact fixture settles")
	return renderer.is_idle()
