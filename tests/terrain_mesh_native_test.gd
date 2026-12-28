extends SceneTree
var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("TERRAIN_MESH_NATIVE: "+message)
func compare(world: WorldData, coords: Vector2i, visuals: TileVisuals) -> void:
	var job = ChunkMeshJob.new()
	job.coords = coords
	job.snapshot = world.capture_region(coords)
	job.visuals = visuals
	job.cells.append(job._flatten_layer(coords*32,0))
	job.water = WaterSurfaceBuilder.build(job.snapshot,coords,TerrainKernel.new())
	for i in range(job.water.profiles.size()): job.water.profiles[i] = WorldTypes.coordinate_hash(i,coords.x,coords.y)&1
	var actual = ChunkMeshBuffer.new()
	var expected = ChunkMeshBuffer.new()
	actual.configure(visuals.texture_size)
	expected.configure(visuals.texture_size)
	var fills = visuals._uniform_terrain
	visuals._uniform_terrain = PackedInt32Array()
	var masks = job._build_terrain(actual,coords*32)
	visuals._uniform_terrain = fills
	reference(expected,job)
	var actual_arrays = actual.finish()
	check(not actual_arrays.is_empty(),"a valid occupied chunk produces native terrain geometry")
	check(actual_arrays == expected.finish(),"all clipped positions, indices, UVs, atlas bounds, kinds and world phases at "+str(coords))
	var merged = ChunkMeshBuffer.new()
	merged.configure(visuals.texture_size)
	check(masks == job._build_terrain(merged,coords*32), "grass uses the same masks after combining terrain")
	var compact = merged.finish()
	check(_same_surface(compact,actual_arrays,visuals,coords),"merged patches cover identical terrain at "+str(coords))
	if job.cells[0].count(WorldTypes.Tile.WATER) == job.cells[0].size():
		check(compact[Mesh.ARRAY_VERTEX].size() == 4,"open ocean needs one quad")

func _same_surface(compact: Array, original: Array, visuals: TileVisuals, coords: Vector2i) -> bool:
	# The reference contains one clipped quad per dual-grid position. Check
	# each once, with exact corner UVs and phases on every unmerged tile.
	var flat = {}
	for key in visuals._uniform_terrain:
		for region: Rect2 in visuals._terrain_blend_lookup[key]:
			var uv = Rect2(region.position/visuals.texture_size,region.size/visuals.texture_size)
			flat[Vector4(uv.position.x,uv.position.y,uv.end.x,uv.end.y)] = key
	var source: PackedVector2Array = original[Mesh.ARRAY_VERTEX]
	var remaining = {}
	for i in range(0,source.size(),4): remaining[source[i]] = i
	var vertices: PackedVector2Array = compact[Mesh.ARRAY_VERTEX]
	var phases: PackedFloat32Array = compact[Mesh.ARRAY_CUSTOM1]
	var phase = FoliageChunkBuilder.animation_origin(coords)
	for i in range(0,vertices.size(),4):
		var rect = Rect2(vertices[i],vertices[i+2]-vertices[i])
		if not rect.has_area(): return false
		var indices = compact[Mesh.ARRAY_INDEX].slice(i*3/2,i*3/2+6)
		if indices != PackedInt32Array([i,i+1,i+2,i,i+2,i+3]): return false
		var bounds = compact[Mesh.ARRAY_CUSTOM0].slice(i*4,i*4+4)
		var fill = flat.get(Vector4(bounds[0],bounds[1],bounds[2],bounds[3]),-1)
		var point = rect.position
		while point.y < rect.end.y:
			if not remaining.has(point): return false
			var start: int = remaining[point]
			if phases[i*4+2] < 0:
				var old = original[Mesh.ARRAY_CUSTOM0].slice(start*4,start*4+4)
				if fill < 0 or flat.get(Vector4(old[0],old[1],old[2],old[3]),-1) != fill: return false
				if phases[i*4] != phase.x or phases[i*4+1] != phase.y: return false
				if phases[i*4+3] != original[Mesh.ARRAY_CUSTOM1][start*4+3]: return false
				if not rect.encloses(Rect2(point,source[start+2]-point)): return false
			else:
				for attr in [Mesh.ARRAY_VERTEX,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1]:
					var n = 4 if attr in [Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1] else 1
					if compact[attr].slice(n*i,n*(i+4)) != original[attr].slice(n*start,n*(start+4)): return false
			remaining.erase(point)
			point.x = source[start+2].x
			if point.x == rect.end.x:
				point = Vector2(rect.position.x,source[start+2].y)
		if point.y != rect.end.y: return false
	return remaining.is_empty()

func check_root_windows() -> void:
	var source = PackedFloat32Array()
	var stride = FoliageChunkBuilder.INSTANCE_FLOATS
	for y in range(-4, 7):
		for x in range(-6, 10):
			var point = Vector3(x * 4, 0, y * FoliageChunkBuilder.GROUND_SCALE)
			MeshObjectBuilder._append(source, Transform3D(Basis.IDENTITY, point), Vector4(x, -source.size()-1, y, 1))
	var previous = PackedInt32Array()
	for origin in [-12, -4, -4, 0, 100, 0, 16]:
		var rect = Rect2(origin, -2, 18, 6)
		var ids = PackedInt32Array()
		var expected = PackedFloat32Array()
		for offset in range(0, source.size(), stride):
			var point = Vector2(source[offset+3], source[offset+11] / FoliageChunkBuilder.GROUND_SCALE)
			if rect.has_point(point):
				ids.append(offset / stride)
				expected.append_array(source.slice(offset, offset + stride))
		var selected = ChunkMeshBuffer.visible_instances(source, rect, previous)
		if ids.is_empty():
			check(selected.is_empty(), "hidden roots have no upload")
			continue
		if ids == previous:
			check(selected.size() == 1 and selected[0] == ids, "unchanged selection reuses the GPU buffer")
		else:
			expected.resize(source.size())
			check(selected == [ids, expected], "tree windows retain ordered transforms and lighting addresses")
		previous = ids

func check_sparse_upload(world: WorldData, visuals: TileVisuals) -> void:
	var job = ChunkMeshJob.new()
	job.snapshot = world.capture_region(Vector2i.ZERO)
	job.visuals = visuals
	job.build()
	var before = job.payload_bytes
	var f = job.foliage
	check(f.mesh_slots.is_empty() and before > 0, "water charges terrain without uploading empty catalogue slots")
	var last = f.meshes.size() - 1
	var n = FoliageChunkBuilder.INSTANCE_FLOATS
	f.meshes[last].resize(n * 3)
	f.meshes[2].resize(n)
	f.mesh_reflections[last].resize(n)
	job._prepare_upload()
	check(f.mesh_slots == PackedInt32Array([2, last]), "sparse upload preserves catalogue order")
	check(job.payload_bytes == before + n * 5 * 4, "cache includes both visible and reflected instances")

func run() -> void:
	check_root_windows()
	var visuals = TileVisuals.new()
	var sea = WorldData.new(64,99)
	compare(sea,Vector2i.ZERO,visuals)
	check_sparse_upload(sea, visuals)
	var sand = TerrainBlendAtlas.Surface.SAND
	check(not visuals._uniform_terrain.has(TerrainBlendAtlas.key(sand,sand,sand,sand)),"sand keeps authored detail")
	for base in [Vector2i.ZERO,Vector2i(-64,-64),Vector2i(33554368,-65536)]:
		var world = WorldData.new(70 if base == Vector2i.ZERO else 0,99)
		world.notifications_enabled = false
		for y in range(96):
			for x in range(96):
				var p = base+Vector2i(x,y)
				if not world.contains(p): continue
				var tile = [WorldTypes.Tile.LAND,WorldTypes.Tile.WATER,WorldTypes.Tile.MUD,WorldTypes.Tile.SAND][WorldTypes.coordinate_hash(p.x,p.y,99)%4]
				world.set_cell(p.x,p.y,0,tile)
		for delta in [Vector2i.ZERO,Vector2i.ONE,Vector2i(2,2)]: compare(world,WorldData.chunk_at(base)+delta,visuals)
	print("TERRAIN_MESH_NATIVE_RESULT: ","PASS" if failures==0 else "FAIL","; failures=",failures)
	quit(int(failures>0))

func reference(builder: ChunkMeshBuffer, job: ChunkMeshJob) -> void:
	var origin = job.coords*WorldTypes.CHUNK_SIZE
	var snapshot = job.snapshot
	var coords = job.coords
	var cells = job.cells
	var water = job.water
	var visuals = job.visuals
	# Display tiles sit between simulation cell centers. Clip to this chunk's
	# exact bounds so terrain cannot paint over a neighbor chunk's structures.
	# The shared halo and world coordinate variant seed make clipped halves agree.
	var size = snapshot.chunk_rect(coords).size * WorldTypes.CELL_SIZE
	var bounds = Rect2(Vector2.ZERO, Vector2(size))
	for y in range(-1, WorldTypes.CHUNK_SIZE):
		for x in range(-1, WorldTypes.CHUNK_SIZE):
			var rect = Rect2(x * 8 + 4, y * 8 + 4, 8, 8)
			var clipped = rect.intersection(bounds)
			if not clipped.has_area():
				continue
			var index = (y + 1) * ChunkMeshJob.STRIDE + x + 1
			var corners = int(visuals.terrain_is_land(cells[0][index]))
			corners |= int(visuals.terrain_is_land(cells[0][index + 1])) << 1
			corners |= int(visuals.terrain_is_land(cells[0][index + ChunkMeshJob.STRIDE])) << 2
			corners |= int(visuals.terrain_is_land(cells[0][index + ChunkMeshJob.STRIDE + 1])) << 3
			var profile = int(water.profiles[index]) | (int(water.profiles[index + 1]) << 1)
			profile |= (int(water.profiles[index + ChunkMeshJob.STRIDE]) << 2) | (int(water.profiles[index + ChunkMeshJob.STRIDE + 1]) << 3)
			var key = visuals.terrain_key(cells[0][index], cells[0][index + 1], cells[0][index + ChunkMeshJob.STRIDE], cells[0][index + ChunkMeshJob.STRIDE + 1], profile)
			var region = visuals.material_region(key, origin + Vector2i(x, y))
			var texture_rect = Rect2(region.position + (clipped.position - rect.position) * WorldTypes.PIXELS_PER_UNIT, clipped.size * WorldTypes.PIXELS_PER_UNIT)
			var kind = 1 if corners == 0 else (3 if corners == 15 else 2)
			var global_origin = (rect.position + Vector2(FoliageChunkBuilder.animation_origin(coords))).posmod(65536.0)
			builder.quad(clipped, texture_rect, Vector4(global_origin.x, global_origin.y, 0, kind), region)
