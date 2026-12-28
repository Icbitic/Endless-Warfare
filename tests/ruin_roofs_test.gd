extends SceneTree
var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("RUIN_ROOFS: "+message)

func run() -> void:
	var feature = IslandFixture.woodland_ruin()
	check(feature.report.ruins[0].blueprint == "cloister", "review the actual woodland ruin")
	var world: WorldData = feature.world
	check(feature.report.roofs.panels >= 8,"production ruins retain substantial connected roof fragments")
	var count = 0
	var covered_floors = 0
	var floor_cells = 0
	var sheets: Dictionary[Vector2i,bool] = {}
	for coords: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for local: Vector3i in chunk.objects:
			floor_cells += int(local.z == WorldTypes.Layer.FLOOR)
			if local.z != WorldTypes.Layer.ROOF: continue
			count += 1
			var pos = coords*32+Vector2i(local.x,local.y)
			check(feature.report.ruins.any(func(site): return site.bounds.has_point(pos)),"roofs are confined to buildings")
			var on_wall = world.has_cell(pos.x,pos.y,WorldTypes.Layer.WALL)
			check(chunk.objects[local] in RuinRoofsPass.SHEETS,"artistic room roofs do not generate a crossed beam lattice")
			if chunk.objects[local] not in RuinRoofsPass.RAFTERS:
				sheets[pos] = true
				covered_floors += int(world.has_cell(pos.x,pos.y,WorldTypes.Layer.FLOOR))
			check(not world.has_cell(pos.x,pos.y,WorldTypes.Layer.PLANT),"roof frame never passes through a tree grown inside the ruins")
			check(on_wall or world.is_walkable(pos),"overhead remnants do not block movement across floors")
			var stored = ChunkCodec.decode(ChunkCodec.encode(chunk))
			check(stored != null and stored.objects == chunk.objects,"network round trip retains independent roof occupancy")
	var again: WorldData = IslandFixture.woodland_ruin().world
	check(world.snapshot() == again.snapshot(),"roof patterns are deterministic")
	check(covered_floors > floor_cells*.15,"the live cloister has roof sheets above rooms; wall caps and bare rafters do not count")
	check(covered_floors == feature.report.roofs.covered_floor_cells,"coverage metrics distinguish real room covering from bearing caps")
	check(feature.report.roofs.covered_rooms > 0 and feature.report.roofs.open_rooms > 0 and feature.report.roofs.edge_rooms > 0,"the cloister mixes roofed rooms, open rooms and eave remnants")
	var visited_sheets: Dictionary[Vector2i,bool] = {}
	var largest_room_sheet = 0
	for start: Vector2i in sheets:
		if visited_sheets.has(start): continue
		var group: Array[Vector2i] = [start]
		visited_sheets[start] = true
		var head = 0
		var floors_in_sheet = 0
		while head < group.size():
			var pos = group[head]
			head += 1
			floors_in_sheet += int(world.has_cell(pos.x,pos.y,WorldTypes.Layer.FLOOR))
			for direction: Vector2i in TerrainGenerationContext.NEIGHBORS:
				var next = pos+direction
				if sheets.has(next) and not visited_sheets.has(next):
					visited_sheets[next] = true
					group.append(next)
		largest_room_sheet = maxi(largest_room_sheet,floors_in_sheet)
	check(largest_room_sheet >= 16,"the real preview retains a readable connected roof section over a room")
	check_supports(world)
	var sample = WorldData.new(64,99)
	sample.notifications_enabled = false
	for y in range(8,28):
		for x in range(8,30):
			sample.set_cell(x,y,0,WorldTypes.Tile.LAND)
			if x in [8,29] or y in [8,27]: sample.set_cell(x,y,WorldTypes.Layer.WALL,WorldTypes.Tile.WALL)
			else: sample.set_cell(x,y,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
	var saved = sample.snapshot()
	var counts = RuinRoofsPass.decorate(sample,Rect2i(8,8,22,20),99)
	check(counts.panels > 0 and counts.collapsed_cells > 0,"a covered room has broad collapsed openings")
	check_supports(sample)
	for chunk: WorldChunkData in sample.chunks.values():
		for key in chunk.objects.keys():
			if key.z == WorldTypes.Layer.ROOF: chunk.objects.erase(key)
	check(sample.snapshot() == saved,"roof decoration changes no floors, walls, paths, trees or ground")
	var visuals = TileVisuals.new()
	var wall_top = visuals.shadow_profile(WorldTypes.Tile.WALL).bounds(0).end.y
	for tile in range(world.content.count()):
		if world.content.layer_for(tile) != WorldTypes.Layer.ROOF: continue
		var profile = visuals.shadow_profile(tile)
		check(profile.casts_shadow() and profile.sprite_height == 0,"invisible roof needs solid casters, not artwork")
		check(profile.contact(0).values.is_empty(),"raised roofs add no baked ground contact shading")
		for box: AABB in profile.boxes(0):
			if is_equal_approx(box.size.y,.5*FoliageChunkBuilder.HEIGHT_SCALE):
				check(is_equal_approx(box.position.y,wall_top),"deck underside meets the wall top and joist top with no air gap")
			else:
				check(is_equal_approx(box.end.y,wall_top),"joists are seated in wall pockets below the deck")
				check(is_equal_approx(box.size.y/FoliageChunkBuilder.HEIGHT_SCALE/8.0,RuinRoofStructure.DEPTH),"physical beam depth matches the real shadow geometry")
				check(is_equal_approx(minf(box.size.x,box.size.z/FoliageChunkBuilder.GROUND_SCALE)/8.0,RuinRoofStructure.WIDTH),"physical beam width matches the real shadow geometry")
	var open = WorldData.new(16,99)
	open.set_cell(4,4,0,WorldTypes.Tile.LAND)
	open.set_cell(4,4,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_PANEL)
	check(open.is_walkable(Vector2i(4,4)) and open.is_clear(4,4),"roof is independent from walking-plane occupancy")
	var area = world.capture_region(WorldData.chunk_at(feature.report.ruins[0].bounds.get_center()))
	var data = {}
	for coords in area.chunks:
		var chunk: WorldChunkData = area.chunks[coords]
		data[coords] = {"terrain":chunk.terrain,"objects":chunk.objects,"water_bodies":chunk.water_bodies,"elevation":chunk.elevation,"landform_height":chunk.landform_height}
	var fields = OverviewLandscape.from_chunks(data,world.world_seed)
	var coverage = 0.0
	for field: PackedColorArray in fields.values():
		for i in range(OverviewLandscape.OBJECTS): coverage += field[i+OverviewLandscape.OBJECTS].a
	check(coverage > 0,"wide views preserve roof shadow coverage without a visible roof surface")
	print("RUIN_ROOFS_RESULT: ","PASS" if failures==0 else "FAIL","; roof_cells=",count,"; report=",feature.report.roofs)
	quit(int(failures>0))

func check_supports(world: WorldData) -> void:
	var roofs: Dictionary[Vector2i,int] = {}
	for coords: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[coords].objects:
			if local.z == WorldTypes.Layer.ROOF:
				roofs[coords*32+Vector2i(local.x,local.y)] = world.chunks[coords].objects[local]
	var visuals = TileVisuals.new()
	var visited: Dictionary[Vector2i,bool] = {}
	for start: Vector2i in roofs:
		if visited.has(start): continue
		var group: Array[Vector2i] = [start]
		visited[start] = true
		var wall_contacts = 0
		var head = 0
		while head < group.size():
			var pos = group[head]
			head += 1
			wall_contacts += int(world.get_cell(pos.x,pos.y,WorldTypes.Layer.WALL) == WorldTypes.Tile.WALL)
			for direction: Vector2i in TerrainGenerationContext.NEIGHBORS:
				var next = pos+direction
				if roofs.has(next) and not visited.has(next) and profiles_touch(visuals.shadow_profile(roofs[pos]),visuals.shadow_profile(roofs[next]),direction):
					visited[next] = true
					group.append(next)
		check(wall_contacts > 0,"each physical roof component rests on surviving masonry")
	for pos: Vector2i in roofs:
		var tile: int = roofs[pos]
		if tile not in [WorldTypes.Tile.ROOF_RAFTER_EW,WorldTypes.Tile.ROOF_RAFTER_NS,WorldTypes.Tile.ROOF_RAFTER_CROSS]: continue
		var axes = [Vector2i.RIGHT,Vector2i.DOWN] if tile == WorldTypes.Tile.ROOF_RAFTER_CROSS else [Vector2i.RIGHT if tile == WorldTypes.Tile.ROOF_RAFTER_EW else Vector2i.DOWN]
		for axis: Vector2i in axes:
			for sign_value in [-1,1]:
				var point = pos
				var supported = false
				for _step in range(64):
					if world.get_cell(point.x,point.y,WorldTypes.Layer.WALL) == WorldTypes.Tile.WALL:
						supported = true
						break
					var next: Vector2i = point+axis*sign_value
					if not roofs.has(next) or not profiles_touch(visuals.shadow_profile(roofs[point]),visuals.shadow_profile(roofs[next]),axis*sign_value): break
					point = next
				check(supported,"each exposed rafter reaches a standing wall at both ends")

func profiles_touch(first: ShadowCasterProfile,second: ShadowCasterProfile,direction: Vector2i) -> bool:
	var translation = Vector3(direction.x*8,0,direction.y*8*FoliageChunkBuilder.GROUND_SCALE)
	for a: AABB in first.boxes(0):
		for source: AABB in second.boxes(0):
			var b = AABB(source.position+translation,source.size)
			var overlap = a.end.min(b.end)-a.position.max(b.position)
			if overlap.y > 0 and (overlap.x > 0 and overlap.z >= -.001 or overlap.z > 0 and overlap.x >= -.001): return true
	return false
