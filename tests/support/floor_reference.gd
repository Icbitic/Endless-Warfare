extends RefCounted

# Whole-map CPU oracle: stamp dual-grid coverage directly into pixels, without
# quarter atlases, chunk meshes or their clipping/UV implementation.
static func paint(world: WorldData, visuals: TileVisuals, atlas: Image) -> Image:
	var side = WorldTypes.CELL_PIXELS
	var mask_side = visuals.terrain_transitions.side
	var image = Image.create(world.map_size * side, world.map_size * side, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	for y in range(-1, world.map_size):
		for x in range(-1, world.map_size):
			var junction = Vector2i(x, y)
			var samples: Array[int] = []
			var corners = 0
			var donors = 0
			for bit in range(4):
				var cell = junction + Vector2i(bit % 2, bit / 2)
				var tile = world.get_cell(cell.x, cell.y, WorldTypes.Layer.FLOOR)
				samples.append(tile)
				var floor_tile = visuals.floor_overlays.has_tile(tile)
				donors += int(floor_tile)
				if floor_tile or world.get_cell(cell.x, cell.y, WorldTypes.Layer.WALL) >= 0:
					corners |= 1 << bit
			if donors == 0: continue
			var masks: Array = visuals.terrain_transitions.coverage[corners]
			var mask: PackedByteArray = masks[visuals._variant(junction, masks.size())]
			for py in range(side):
				for px in range(side):
					if not mask[(py * mask_side / side) * mask_side + px * mask_side / side]: continue
					var point = junction * side + Vector2i(side / 2 + px, side / 2 + py)
					if not Rect2i(Vector2i.ZERO, image.get_size()).has_point(point): continue
					var owner = Vector2i(point.x / side, point.y / side)
					var tile = world.get_cell(owner.x, owner.y, WorldTypes.Layer.FLOOR)
					if not visuals.floor_overlays.has_tile(tile):
						# Empty ground only receives the rounded corner of three
						# actual paved neighbours, never an extension from walls.
						if donors != 3: continue
						if tile >= 0 or world.get_cell(owner.x, owner.y, WorldTypes.Layer.WALL) >= 0: continue
						if not visuals.terrain_is_land(world.get_cell(owner.x, owner.y, 0)): continue
						var distance = 3
						for bit in range(4):
							var sample = junction + Vector2i(bit % 2, bit / 2)
							var next = absi(sample.x - owner.x) + absi(sample.y - owner.y)
							if visuals.floor_overlays.has_tile(samples[bit]) and next < distance:
								distance = next
								tile = samples[bit]
					if not visuals.floor_overlays.has_tile(tile): continue
					var source = Vector2i(visuals.tile_region(tile, WorldTypes.Layer.FLOOR, 0, owner).position)
					image.set_pixelv(point, atlas.get_pixelv(source + point % side))
	return image
