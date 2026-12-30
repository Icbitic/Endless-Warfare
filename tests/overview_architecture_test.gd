extends SceneTree

var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_ARCHITECTURE: "+message)

func run() -> void:
	var visuals = TileVisuals.new()
	var ink = visuals.texture.get_image()
	_check_settlement(visuals, ink)
	_check_light(visuals, ink)
	_check_shore_variants(visuals, ink)
	_check_trail(visuals, ink)
	var objects = {}
	for y in range(8,12):
		for x in range(29,35):
			objects[Vector3i(x,y,WorldTypes.Layer.FLOOR)] = WorldTypes.Tile.CLEAN_FLOOR
	objects[Vector3i(30,9,WorldTypes.Layer.ROOF)] = WorldTypes.Tile.ROOF_PANEL
	objects[Vector3i(31,9,WorldTypes.Layer.ROOF)] = WorldTypes.Tile.ROOF_BROKEN_N
	objects[Vector3i(32,9,WorldTypes.Layer.ROOF)] = WorldTypes.Tile.ROOF_PANEL_CROSS
	var area = Rect2i(16,0,32,32)
	for stride in [1,2]:
		var density = 2/stride
		var images = OverviewArchitecture.build(area,stride,objects,visuals,ink,func(): return false)
		check(images[0].get_size()==area.size*density,"architecture remains bounded by field size and native sampling")
		check(images[0].get_pixel(12*density,9*density).a==0.0,"floor colour never expands into the adjacent unpaved cell")
		check(images[0].get_pixel(13*density,9*density).a>0.99,"the actual first floor cell retains its footprint")
		check(images[0].get_pixel(19*density,9*density).a==0.0,"the opposite floor edge stays inside its authoritative cell")
		var full = 0.0
		var broken = 0.0
		var cross = 0.0
		for y in range(density):
			for x in range(density):
				full += images[1].get_pixel(14*density+x,9*density+y).r
				broken += images[1].get_pixel(15*density+x,9*density+y).r
				cross += images[1].get_pixel(16*density+x,9*density+y).r
		check(is_equal_approx(full,float(density*density)),"solid roof fully shelters its own cell")
		check(absf(broken/float(density*density)-60.0/64.0)<0.005,"broken roof retains its authored missing 2x2 corner")
		check(is_equal_approx(cross,full),"rafters overlapping a complete panel never double its cover")
		check(images[1].get_pixel(17*density,9*density).r==0.0,"roof cover never bleeds into an unroofed neighbour")
		var shifted = {}
		var delta = Vector2i(-640000000,640000000)
		for cell in objects: shifted[cell+Vector3i(delta.x,delta.y,0)] = objects[cell]
		var distant = OverviewArchitecture.build(Rect2i(area.position+delta,area.size),stride,shifted,visuals,ink,func(): return false)
		check(images[0].get_data()==distant[0].get_data() and images[1].get_data()==distant[1].get_data(),"distant signed coordinates preserve exact architecture and roof pixels")
		var pan = OverviewArchitecture.build(Rect2i(area.position+Vector2i(4,0),area.size),stride,objects,visuals,ink,func(): return false)
		check(images[0].get_region(Rect2i(4*density,0,28*density,32*density)).get_data()==pan[0].get_region(Rect2i(0,0,28*density,32*density)).get_data(),"overlapping pans preserve the same world-aligned masonry samples")
		var bridge_objects = {Vector3i(31,15,WorldTypes.Layer.PATH):WorldTypes.Tile.BRIDGE}
		var bridge = OverviewArchitecture.build(Rect2i(16,0,32,32),stride,bridge_objects,visuals,ink,func(): return false)[0]
		var supports = bridge.get_region(Rect2i(15*density,16*density,density,density))
		check(not supports.is_invisible(),"horizontal bridge supports retain their second authored row")
		var clipped_bridge = OverviewArchitecture.build(Rect2i(16,16,32,32),stride,bridge_objects,visuals,ink,func(): return false)[0]
		check(supports.get_data()==clipped_bridge.get_region(Rect2i(15*density,0,density,density)).get_data(),"supports from just outside the field retain the same clipped pixels")
	var baseline = {Vector2i.ZERO:{"objects":{Vector3i(1,1,WorldTypes.Layer.WALL):WorldTypes.Tile.WALL,Vector3i(2,1,WorldTypes.Layer.ROOF):WorldTypes.Tile.ROOF_PANEL}}}
	var translated = {}
	var offset = Vector2i(-19,35)
	OverviewArchitecture.collect(baseline,offset,Rect2i(-32,32,32,32),translated)
	check(translated.has(Vector3i(-18,36,WorldTypes.Layer.WALL)),"procedural island-local objects are placed in global cells")
	var removed = {}
	OverviewArchitecture.collect(baseline,offset,Rect2i(-32,32,32,32),removed,{Vector2i(-1,1):{"objects":{}}})
	check(removed.is_empty(),"authoritative empty chunks suppress procedural walls and roofs")
	var cancelled = OverviewArchitecture.build(area,1,objects,visuals,ink,func(): return true)
	check(cancelled[0].get_used_rect().size==Vector2i.ZERO,"cancelled build never publishes partial masonry")
	_job_integration(visuals,ink)
	print("OVERVIEW_ARCHITECTURE_RESULT: ","PASS" if failures==0 else "FAIL","; cell edges, roof union, signed coordinates, panning, procedural discovery and authoritative removal")
	quit(int(failures>0))

func _job_integration(visuals: TileVisuals, ink: Image) -> void:
	# A general site search can return a roofless camp. Use the same
	# surviving chapel as the close-range roof and lighting checks.
	var source: WorldData = IslandFixture.woodland_ruin().world
	var roof_cell = Vector2i.ZERO
	var found = false
	for coords: Vector2i in source.chunks:
		for local: Vector3i in source.chunks[coords].objects:
			if local.z != WorldTypes.Layer.ROOF or source.chunks[coords].objects[local] != WorldTypes.Tile.ROOF_PANEL: continue
			roof_cell = coords*32+Vector2i(local.x,local.y)
			found = true
			break
		if found: break
	check(found,"procedural fixture contains a roof")
	if not found: return
	var job = OverviewMapJob.new()
	job.bounds = Rect2i(roof_cell-Vector2i.ONE*16,Vector2i.ONE*32)
	job.stride = 2
	job.seed_value = source.world_seed
	job.finite_size = source.map_size
	job.island_survey = source.island_survey
	job.individual_trees = false
	job.visuals = visuals
	job.terrain_ink = ink
	job.terrain_mask = visuals.terrain_surface_mask.get_image()
	for coords in source.chunks:
		var c = source.chunks[coords]
		job.chunks[coords] = {"terrain":c.terrain,"objects":c.objects,"elevation":c.elevation,"settlement":c.settlement,"water_bodies":c.water_bodies}
	job.build()
	check(job.roof_coverage.get_pixelv(_structure_pixel(job,roof_cell)).r>0.99,"external snapshot contributes exact roof coverage")
	check(not job.architecture.is_invisible(),"masonry appears on the chart")
	WorldMapSummary.overlay(job.chunks,PackedInt32Array([roof_cell.x,roof_cell.y,WorldTypes.Layer.ROOF,-1]),job.bounds)
	job.build()
	check(job.roof_coverage.get_pixelv(_structure_pixel(job,roof_cell)).r==0.0,"summary roof deletion overrides the baseline")
	var removed = WorldChunkData.new()
	removed.terrain.fill(WorldTypes.Tile.LAND)
	job.chunks = {WorldData.chunk_at(roof_cell):{"terrain":removed.terrain,"objects":{},"water_bodies":removed.water_bodies}}
	job.build()
	check(job.roof_coverage.get_pixelv(_structure_pixel(job,roof_cell)).r==0.0 and job.architecture.get_pixelv(_structure_pixel(job,roof_cell)).a==0.0,
		"authoritative empty loaded chunks erase generated floors and roofs")
	var local = roof_cell-WorldData.chunk_at(roof_cell)*32
	job.chunks[WorldData.chunk_at(roof_cell)].objects[Vector3i(local.x,local.y,WorldTypes.Layer.ROOF)] = WorldTypes.Tile.ROOF_PANEL
	job.build()
	check(job.roof_coverage.get_pixelv(_structure_pixel(job,roof_cell)).r>0.99,"newer loaded roofs take priority over an older deletion summary")

# Test the shader transform as well as the cropped colour and roof planes.
func _structure_pixel(job: OverviewMapJob, cell: Vector2i) -> Vector2i:
	var uv = (Vector2(cell-job.bounds.position)+Vector2(0.5,0.5))/Vector2(job.bounds.size)
	var transform = job.architecture_uv
	uv = uv*Vector2(transform.x,transform.y)+Vector2(transform.z,transform.w)
	var size = job.roof_coverage.get_size()
	return Vector2i((uv*Vector2(size)).floor()).clamp(Vector2i.ZERO,size-Vector2i.ONE)

func _check_shore_variants(visuals: TileVisuals, ink: Image) -> void:
	const Art = preload("res://core/world/settlement_art.gd")
	var area = Rect2i(-56,11,80,8)
	var sites = {}
	for x in range(area.position.x+2,area.end.x,5):
		sites[Vector3i(x,15,OverviewArchitecture.FIXTURE)] = Art.FIXTURES.find("sea-arch")
	var preset = visuals.mesh_objects.presets["fixture:sea-arch"]
	var swatches = {}
	for world_seed in [99,110]:
		var map = OverviewArchitecture.build(area,1,sites,visuals,ink,func(): return false,world_seed)[0]
		for cell in sites:
			var root = Vector2i(cell.x,cell.y)
			var native = MeshObjectBuilder.variant_for(preset,root,world_seed)
			var stamp = map.get_region(Rect2i((root - area.position - Vector2i.ONE) * 2,Vector2i(6,4)))
			check(not stamp.is_invisible(),"each shore landmark survives chart sampling")
			if swatches.has(native.art):
				check(swatches[native.art] == stamp.get_data(),"the same native sea arch always uses the same distant silhouette")
			else:
				check(not stamp.get_data() in swatches.values(),"different arch variants have independent map stamps")
				swatches[native.art] = stamp.get_data()
	check(swatches.size() >= 2 and swatches.size() == preset.variants.size(),"the view samples the full family of shore arches")

func _check_trail(visuals: TileVisuals, ink: Image) -> void:
	const Art = preload("res://core/world/settlement_art.gd")
	const Details = preload("res://core/rendering/settlement_details.gd")
	var world = WorldData.new(96, 819)
	world.climate_enabled = true
	world.climate_seed = 37
	world.climate_offset = WorldGeography.cell_at(0, 76) + Vector2i(-768, 0) - Vector2i.ONE * 32
	# Put the party's instrument and supplies on opposite sides of a chunk
	# corner. Deliberately load the supply chest before the instrument.
	var anchor = WorldChunkData.new()
	var supply = WorldChunkData.new()
	var spot = Vector2i(33, 31)
	var parcel = Art.FIXTURES.find("parcel")
	supply.decorate(31 * 32 + 1, Art.Finish.NONE, parcel)
	anchor.decorate(32 + 30, Art.Finish.NONE, Art.FIXTURES.find("survey-tripod"))
	world.chunks[Vector2i.RIGHT] = supply
	world.chunks[Vector2i.DOWN] = anchor
	var saved = ChunkCodec.encode(supply)
	for owner in world.chunks:
		var data = Details.new(world, owner)
		check(data.furniture.any(func(p): return p.cell == spot and p.preset == "fixture:ice-samples"),
			"the same expedition is visible from either chunk")
		check(data.clear.has(spot + Vector2i.ONE), "no grass in the case")
	var area = Rect2i(24, 24, 16, 16)
	var objects = {}
	OverviewArchitecture.collect(world.chunks, Vector2i.ZERO, area, objects)
	var geography = {"enabled":true, "seed":world.climate_seed, "offset":world.climate_offset}
	var art: Image = load("res://asset/structures/settlements/ice-samples/art.png").get_image()
	var tile = Rect2(art.get_width() / 2 - 8, art.get_height() - 16, 16, 16)
	for stride in [1, 2]:
		var density = 2 / stride
		var map = OverviewArchitecture.build(area, stride, objects, visuals, ink, func(): return false, world.world_seed, geography)[0]
		var sample = map.get_region(Rect2i((spot - area.position) * density, Vector2i.ONE * density))
		var expected = OverviewArchitecture._pigment(art, tile, density, 16)
		check(sample.get_data() == expected.get_data(), "wide view samples the same case as the close view")
	world.climate_offset.x += WorldGeography.CIRCUMFERENCE
	check(Details.new(world, Vector2i.RIGHT).furniture[0].kind == "ice-samples", "trip follows the wrapped world")
	check(saved == ChunkCodec.encode(supply), "survey supplies are a drawing choice only")
	world.climate_enabled = false
	check(Details.new(world, Vector2i.RIGHT).furniture[0].kind == "parcel", "plain worlds keep their original parcel")
	world.climate_enabled = true
	supply.decorate(31 * 32 + 1, Art.Finish.TIMBER, parcel)
	check(Details.new(world, Vector2i.RIGHT).furniture[0].kind == "parcel", "leave furnished yards alone")
	supply.decorate(31 * 32 + 1, Art.Finish.NONE, parcel)
	anchor.set_cell(Vector2i(30, 1), WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	check(Details.new(world, Vector2i.RIGHT).furniture[0].kind == "parcel", "a removed landmark cannot equip its neighbours")

func _check_settlement(visuals: TileVisuals, ink: Image) -> void:
	const Art = preload("res://core/world/settlement_art.gd")
	var chunk = WorldChunkData.new()
	for x in [4,5]:
		chunk.set_cell(Vector2i(x,5), WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
		chunk.decorate(5*32+x, Art.Finish.TIMBER if x == 4 else Art.Finish.LIMESTONE, 0)
	chunk.decorate(16*32+18, 0, Art.FIXTURES.find("beacon"))
	for x in [6,7]:
		chunk.set_cell(Vector2i(x,5), WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
		chunk.decorate(5*32+x, Art.Finish.TIMBER, Art.INTERIOR + Art.Part.BLUE + x-6)
	var area = Rect2i(-32,0,32,32)
	var objects = {}
	OverviewArchitecture.collect({Vector2i.ZERO:chunk},area.position,area,objects)
	for stride in [1,2]:
		var density = 2/stride
		var image = OverviewArchitecture.build(area,stride,objects,visuals,ink,func(): return false)[0]
		var timber = image.get_pixel(4*density,5*density)
		var stone = image.get_pixel(5*density,5*density)
		check(stone.g - timber.g > 0.13, "finish survives the transition to a distant village")
		var partial = objects.duplicate()
		partial.erase(Vector3i(-26,5,OverviewArchitecture.FIXTURE))
		var edited = OverviewArchitecture.build(area,stride,partial,visuals,ink,func(): return false)[0]
		# At one pixel per cell the quilt and boards can have the same blue
		# channel. Check the entire cell against the painted bed over timber.
		var cell = Rect2i(Vector2i(7, 5) * density, Vector2i.ONE * density)
		var expected = image.get_region(Rect2i(Vector2i(4, 5) * density, cell.size))
		check(edited.get_region(cell).get_data() == expected.get_data(), "a removed headboard takes the quilt with it")
		var furnished = image.get_region(cell).get_data()
		check(furnished != expected.get_data(), "a complete bed is visible against the timber")
		var tile = Rect2(Art.Part.BLUE_END * 16, 0, 16, 16)
		var quilt = OverviewArchitecture._pigment(visuals.interiors.art, tile, density, 16)
		expected.blend_rect(quilt, Rect2i(Vector2i.ZERO, cell.size), Vector2i.ZERO)
		check(furnished == expected.get_data(), "the distant house shows its blue quilt over the boards")
		var clip = Rect2i(-20,10,12,5)
		var drawing = OverviewArchitecture.build(clip,stride,objects,visuals,ink,func(): return false)[0]
		check(not drawing.is_invisible(), "a landmark below the visible area retains its upper storey")
		var region = Rect2i((clip.position-area.position)*density,clip.size*density)
		check(drawing.get_data() == image.get_region(region).get_data(), "landmark paint stays fixed while panning")
	var loaded = {}
	OverviewArchitecture.collect({Vector2i.ZERO:{"objects":chunk.objects,"settlement":chunk.settlement}},area.position,area,loaded)
	check(loaded == objects, "streamed and procedural architecture agree on all fittings")

func _check_light(visuals: TileVisuals, ink: Image) -> void:
	const Art = preload("res://core/world/settlement_art.gd")
	const L = WorldTypes.Layer
	var area = Rect2i(-640000008,640000000,16,8)
	var objects = {}
	for x in range(1,12):
		var p = area.position + Vector2i(x,3)
		objects[Vector3i(p.x,p.y,L.FLOOR)] = WorldTypes.Tile.CLEAN_FLOOR
		objects[Vector3i(p.x,p.y,OverviewArchitecture.FINISH)] = Art.Finish.TIMBER
		objects[Vector3i(p.x,p.y,L.ROOF)] = WorldTypes.Tile.ROOF_PANEL
	var slot = Vector3i(area.position.x+2,area.position.y+3,OverviewArchitecture.FIXTURE)
	objects[slot + Vector3i(6,0,0)] = Art.INTERIOR + Art.Part.SIDE_DOOR
	for stride in [1,2]:
		var density = 2 / stride
		var dark = OverviewArchitecture.build(area,stride,objects,visuals,ink,func(): return false)[1]
		check(dark.get_format() == Image.FORMAT_R8, "unlit architecture only needs a shelter mask")
		objects[slot] = Art.INTERIOR + Art.Part.LAMP
		var lit = OverviewArchitecture.build(area,stride,objects,visuals,ink,func(): return false)[1]
		var lamp = lit.get_pixel(2*density,3*density).g
		var corner = lit.get_pixel(6*density,3*density).g
		check(lamp > corner and corner > 0.0, "the far room still has a source and a dimmer pool of reflected light")
		for x in [0,8,9,10]:
			check(lit.get_pixel(x*density,3*density).g == 0.0, "a closed door and the next room stay dark")
		lit.convert(Image.FORMAT_R8)
		check(lit.get_data() == dark.get_data(), "adding light preserves every roof sample")
		objects.erase(slot)
		var empty = OverviewArchitecture.build(area,stride,objects,visuals,ink,func(): return false)[1]
		check(empty.get_data() == dark.get_data(), "removing the lamp clears its indirect light")
