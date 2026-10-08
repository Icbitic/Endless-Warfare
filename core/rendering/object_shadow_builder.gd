class_name ObjectShadowBuilder
extends RefCounted

# Worker-only presentation buffers. Each occupied object layer is considered
# independently, so a plant and fence in the same cell both keep their shadow.
static func build(cells: Array[PackedInt32Array], coords: Vector2i, visuals: TileVisuals, seed_value: int) -> Dictionary:
	var casters = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var sprites = [PackedFloat32Array(), PackedFloat32Array()]
	var bushes = PackedFloat32Array()
	var origin = FoliageChunkBuilder.animation_origin(coords)
	for y in range(FoliageChunkBuilder.SIZE):
		for x in range(FoliageChunkBuilder.SIZE):
			var index = (y + 1) * FoliageChunkBuilder.STRIDE + x + 1
			for layer in [WorldTypes.Layer.WALL, WorldTypes.Layer.FENCE, WorldTypes.Layer.PLANT]:
				var tile = cells[layer][index]
				if tile < 0:
					continue
				var profile = visuals.shadow_profile(tile)
				var root = Vector2(x * 8 + 4, y * 8 + 7)
				var key = FoliageChunkBuilder._hash(origin.x + int(root.x), origin.y + int(root.y), seed_value)
				var variety = float(key & 65535) / 65535.0
				var bush_height = (profile.y if profile.y > 0 else 7.0) * FoliageChunkBuilder.HEIGHT_SCALE
				var bush_width = 9.5 + variety * 1.5
				var bush_scale = Vector3(bush_width, bush_height, bush_width * FoliageChunkBuilder.GROUND_SCALE)
				var bush_center = Vector3(root.x, 0.08, root.y * FoliageChunkBuilder.GROUND_SCALE)
				var bush_data = Vector4(origin.x + root.x, origin.y + root.y, variety, 0.0)
				if layer == WorldTypes.Layer.PLANT and visuals.spatial_bush(tile):
					FoliageChunkBuilder._append_instance(bushes, bush_center, bush_scale, bush_data)
				if profile.x <= 0 or profile.y <= 0:
					continue
				var height = profile.y * FoliageChunkBuilder.HEIGHT_SCALE
				var shape = int(profile.x)
				if shape == TileVisuals.ShadowShape.BUSH:
					FoliageChunkBuilder._append_instance(casters[2], bush_center, bush_scale, bush_data)
				elif shape == TileVisuals.ShadowShape.SPRITE:
					var region = _region(tile, layer, index, cells, visuals, coords * FoliageChunkBuilder.SIZE + Vector2i(x, y))
					var animation = visuals.animation_region(region)
					var bottom_margin = visuals.sprite_bottom_margin(region) if animation.kind == EnvironmentAnimationAtlas.Kind.STILL else 0.0
					region = animation.region
					var center = Vector3(x * 8 - animation.padding + region.size.x * 0.5, 0.08, (y * 8 + 8) * FoliageChunkBuilder.GROUND_SCALE)
					if animation.kind == EnvironmentAnimationAtlas.Kind.STILL:
						# Static silhouette cards stand at the opaque sprite foot,
						# not the transparent bottom of its texture rectangle. Let
						# the lowest solid row overlap bare ground and raised floors.
						center.y = -height * bottom_margin / region.size.y - 0.06
						center.z -= bottom_margin * FoliageChunkBuilder.GROUND_SCALE
					var scale_value = Vector3(region.size.x, height, region.size.x * FoliageChunkBuilder.GROUND_SCALE)
					var bounds = Vector4(region.position.x / visuals.texture_size.x, region.position.y / visuals.texture_size.y, region.size.x / visuals.texture_size.x, region.size.y / visuals.texture_size.y)
					FoliageChunkBuilder._append_instance(sprites[int(animation.kind != EnvironmentAnimationAtlas.Kind.STILL)], center, scale_value, bounds)
				elif shape == TileVisuals.ShadowShape.FOOTPRINT:
					var region = _region(tile, layer, index, cells, visuals, coords * FoliageChunkBuilder.SIZE + Vector2i(x, y))
					var base = Vector2(x * 8, y * 8)
					if layer == WorldTypes.Layer.PLANT:
						base.y += 8 - region.size.y
					for rect: Rect2i in visuals.shadow_footprint(region):
						var midpoint = base + Vector2(rect.position) + Vector2(rect.size) * 0.5
						var center = Vector3(midpoint.x, height * 0.5, midpoint.y * FoliageChunkBuilder.GROUND_SCALE)
						var scale_value = Vector3(rect.size.x, height, rect.size.y * FoliageChunkBuilder.GROUND_SCALE)
						FoliageChunkBuilder._append_instance(casters[0], center, scale_value, Vector4(0, 0, 1, 0))
				else:
					var box = shape == TileVisuals.ShadowShape.BOX
					var scale_value = Vector3(8.0, height, 8.0 * FoliageChunkBuilder.GROUND_SCALE) if box else Vector3(5.8, height * 0.72, 5.0 * FoliageChunkBuilder.GROUND_SCALE)
					var root_y = y * 8 + (4 if box else 7)
					var center = Vector3(root.x, height * (0.5 if box else 0.6), root_y * FoliageChunkBuilder.GROUND_SCALE)
					FoliageChunkBuilder._append_instance(casters[shape - 1], center, scale_value, Vector4(origin.x + root.x, origin.y + root_y, shape, height))
					if shape == TileVisuals.ShadowShape.CANOPY:
						# The raised crown needs a grounded trunk. Reuse the box
						# batch with its fixed-shape flag so wind only moves leaves.
						# A small overlap below the surface keeps contact on raised
						# floors as well as bare ground, without a painted overlay.
						var trunk_height = height * 0.6
						var trunk_center = Vector3(root.x, trunk_height * 0.5 - 0.06, root_y * FoliageChunkBuilder.GROUND_SCALE)
						var trunk_scale = Vector3(2.0, trunk_height + 0.12, 2.0 * FoliageChunkBuilder.GROUND_SCALE)
						FoliageChunkBuilder._append_instance(casters[0], trunk_center, trunk_scale, Vector4(0, 0, 1, 0))
	return {"casters": casters, "sprites": sprites, "bushes": bushes}

static func _region(tile: int, layer: int, index: int, cells: Array[PackedInt32Array], visuals: TileVisuals, position: Vector2i) -> Rect2:
	if layer == WorldTypes.Layer.PLANT:
		if visuals.is_farm_row(tile):
			var mask = int(visuals.is_farm_row(cells[WorldTypes.Layer.FLOOR][index - 1])) * 8
			mask |= int(visuals.is_farm_row(cells[WorldTypes.Layer.FLOOR][index + 1])) * 32
			return visuals.tile_region(tile, layer, mask, position)
		return visuals.plant_regions[tile]
	var mask = 0
	var bit = 0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if visuals.tiles_connect(tile, cells[layer][index + dy * FoliageChunkBuilder.STRIDE + dx]):
				mask |= 1 << bit
			bit += 1
	return visuals.tile_region(tile, layer, mask, position)
