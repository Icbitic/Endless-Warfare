extends RefCounted

# Authored Aurora strata, from the lip to the foot of a raised bank.
const BANK_COLOURS = [Color8(140, 128, 90), Color8(126, 110, 96), Color8(85, 85, 85), Color8(59, 45, 31), Color8(102, 102, 102)]

# Atlas and lighting fixtures draw authored test objects, not procedural habitat
# paint/props that their independent reference images do not describe.
static func isolate_authored_objects(renderer: WorldRenderer) -> void:
	renderer.island_ground_enabled = false
	renderer._visuals.mesh_objects.details_enabled = false
	renderer._visuals.mesh_objects.island_details_enabled = false
	renderer.refresh()

# A direct comparison to the source atlas needs one source pixel per
# raster texel. Restore the shipped compositor to test the final view too.
static func native_atlas(renderer: WorldRenderer) -> Callable:
	var pass_view = renderer._foliage_pass
	var display = pass_view.display
	var compositor = display.material
	var filter = display.texture_filter
	var stable = pass_view.stable_zoom_sampling
	pass_view.stable_zoom_sampling = false
	display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	display.material = null
	return func():
		display.material = compositor
		display.texture_filter = filter
		pass_view.stable_zoom_sampling = stable

static func root_contact_pixel(renderer: WorldRenderer, cell: Vector2i) -> Vector2i:
	var library = renderer._visuals.mesh_objects
	var preset: Dictionary = library.presets["woodland:tree"]
	var variant = MeshObjectBuilder.variant_for(preset, cell, renderer.world.world_seed)
	var placement = MeshObjectBuilder.transform_for(preset, variant, cell, cell, renderer.world.world_seed)
	# The artist's pivot is the actual planting point. A lighting probe may
	# sit away from it, particularly on an asymmetric or multi-stem tree.
	return Vector2i(Vector2(placement.origin.x, placement.origin.z / FoliageChunkBuilder.GROUND_SCALE).round())
