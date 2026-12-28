extends RefCounted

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
	for entry: Dictionary in library.lightloom_entries:
		if entry.bundle.id != variant.art: continue
		for shape: Dictionary in entry.bundle.geometry.primitives:
			if shape.role == "root" and float(shape.center[1])-float(shape.radii[1]) <= 0.0:
				var point = placement * Vector3(shape.center[0], 0.0, shape.center[2])
				return Vector2i(Vector2(point.x, point.z / FoliageChunkBuilder.GROUND_SCALE).round())
	assert(false,"Tree requires a grounded root volume")
	return cell * 8 + Vector2i(4,8)
