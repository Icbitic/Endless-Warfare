class_name ObjectShadowBuilder
extends RefCounted

# Instances consume shared asset profiles. Compound solids, silhouettes and
# shrub silhouettes keep the existing chunk batches; no per-object scene nodes.
static func build(cells: Array[PackedInt32Array], coords: Vector2i, visuals: TileVisuals, seed_value: int, windows: Dictionary = {}) -> Dictionary:
	var casters = [PackedFloat32Array(), PackedFloat32Array()]
	var sprites = [PackedFloat32Array(), PackedFloat32Array()]
	var bushes = PackedFloat32Array()
	var box_bounds = AABB()
	var bush_solids = PackedFloat32Array()
	var bush_bounds = AABB()
	var origin = FoliageChunkBuilder.animation_origin(coords)
	var layers = PackedInt32Array()
	for layer in visuals.shadow_layers:
		if cells[layer].count(-1) != cells[layer].size():
			layers.append(layer)
	if layers.is_empty():
		return {"casters": casters, "sprites": sprites, "bushes": bushes, "box_bounds": box_bounds, "bush_solids": bush_solids, "bush_bounds": bush_bounds}
	for y in range(FoliageChunkBuilder.SIZE):
		for x in range(FoliageChunkBuilder.SIZE):
			var cell = Vector2i(x, y)
			var base = Vector2(cell * WorldTypes.CELL_SIZE)
			var translation = Vector3(base.x, 0.0, base.y * FoliageChunkBuilder.GROUND_SCALE)
			var index = (y + 1) * FoliageChunkBuilder.STRIDE + x + 1
			for layer in layers:
				var tile = cells[layer][index]
				if not visuals.has_tile(tile):
					continue
				var profile = visuals.shadow_profile(tile)
				if not profile.casts_shadow():
					continue
				if not windows.is_empty() and (layer == WorldTypes.Layer.WALL or layer == WorldTypes.Layer.ROOF):
					var face: int = windows.get(coords * FoliageChunkBuilder.SIZE + cell, -1)
					if face >= 0:
						if layer == WorldTypes.Layer.ROOF: continue
						profile = visuals.interiors.window_frames[face]
				var mask = _connection_mask(tile, layer, index, cells, visuals) if profile.connected or profile.sprite_height > 0.0 else 0
				var bush = visuals.spatial_bush(tile)
				profile.append_solids(bush_solids if bush else casters[0], translation, mask)
				var bounds = profile.bounds(mask)
				if bounds.has_volume():
					bounds.position += translation
					if bush:
						bush_bounds = bush_bounds.merge(bounds) if bush_bounds.has_volume() else bounds
					else:
						box_bounds = box_bounds.merge(bounds) if box_bounds.has_volume() else bounds
				var root = base + profile.anchor
				if profile.shrub_height > 0.0:
					var key = FoliageChunkBuilder._hash(origin.x + int(root.x), origin.y + int(root.y), seed_value)
					var variety = float(key & 65535) / 65535.0
					var style = float((key >> 16) % visuals.shrub_variant_count)
					var width = lerpf(profile.shrub_width.x, profile.shrub_width.y, variety)
					var height = profile.shrub_height
					var scale_value = Vector3(width, height, width * FoliageChunkBuilder.GROUND_SCALE)
					var center = Vector3(root.x, -ShadowCasterProfile.CONTACT_OVERLAP, root.y * FoliageChunkBuilder.GROUND_SCALE)
					var data = Vector4(origin.x + root.x, origin.y + root.y, variety, style)
					FoliageChunkBuilder._append_instance(casters[1], center, scale_value, data)
					if visuals.spatial_bush(tile):
						FoliageChunkBuilder._append_instance(bushes, center, scale_value, data)
				if profile.sprite_height <= 0.0:
					continue
				var region = visuals.tile_region(tile, layer, mask, coords * FoliageChunkBuilder.SIZE + cell)
				_append_sprite(sprites, root, region, profile.sprite_height, visuals, coords * FoliageChunkBuilder.SIZE + cell)
	return {"casters": casters, "sprites": sprites, "bushes": bushes, "box_bounds": box_bounds, "bush_solids": bush_solids, "bush_bounds": bush_bounds}

static func _append_sprite(sprites: Array, root: Vector2, source: Rect2, height: float, visuals: TileVisuals, position: Vector2i) -> void:
	var animation = visuals.animation_region(source, position)
	var region: Rect2 = animation.region
	# The planted crop pose, like every other card, has an unpainted
	# margin. Start the projection at its actual lowest opaque row.
	var margin = visuals.sprite_bottom_margin(region)
	var center = Vector3(root.x, -height * margin / region.size.y - ShadowCasterProfile.CONTACT_OVERLAP,
		(root.y - margin / WorldTypes.PIXELS_PER_UNIT) * FoliageChunkBuilder.GROUND_SCALE)
	var width = region.size.x / WorldTypes.PIXELS_PER_UNIT
	var scale_value = Vector3(width, height, width * FoliageChunkBuilder.GROUND_SCALE)
	var bounds = Vector4(region.position.x / visuals.texture_size.x, region.position.y / visuals.texture_size.y, region.size.x / visuals.texture_size.x, region.size.y / visuals.texture_size.y)
	FoliageChunkBuilder._append_instance(sprites[int(animation.kind != EnvironmentAnimationAtlas.Kind.STILL)], center, scale_value, bounds)

static func _connection_mask(tile: int, layer: int, index: int, cells: Array[PackedInt32Array], visuals: TileVisuals) -> int:
	if visuals.is_farm_row(tile):
		return int(visuals.is_farm_row(cells[WorldTypes.Layer.FLOOR][index - 1])) * 8 | int(visuals.is_farm_row(cells[WorldTypes.Layer.FLOOR][index + 1])) * 32
	var mask = 0
	var bit = 0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if visuals.tiles_connect(tile, cells[layer][index + dy * FoliageChunkBuilder.STRIDE + dx]):
				mask |= 1 << bit
			bit += 1
	return mask
