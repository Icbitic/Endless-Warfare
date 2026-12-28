extends SceneTree

var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
 if not value:
  failures += 1
  push_error("OVERVIEW_SURFACE: "+message)
func run() -> void:
 var visuals = TileVisuals.new()
 var ink = visuals.texture.get_image()
 var mask = visuals.terrain_surface_mask.get_image()
 _check_atlas(visuals, ink, mask)
 var land = WorldChunkData.new()
 land.terrain.fill(WorldTypes.Tile.LAND)
 var source = {Vector2i.ZERO:{"terrain":land.terrain,"objects":{},"source_id":"surface-test-land","source_revision":0}}
 var partial = OverviewSurface.new(source,visuals,ink,mask)
 var partial_images = partial.build(Rect2i(0,0,32,32),1,func(): return false)
 check(partial_images[1].get_pixel(63,32).a<0.01,"missing right neighbour cannot invent a shoreline")
 check(partial_images[1].get_pixel(32,63).a<0.01,"missing bottom neighbour cannot invent a shoreline")
 check(partial_images[1].get_pixel(32,32).a>0.99,"known interior terrain remains visible")
 check(partial_images[1].get_pixel(32,32).b>0.99,"native grass stencil retains the regional habitat receiver")
 var complete = OverviewSurface.new(source,visuals,ink,mask,64)
 var complete_images = complete.build(Rect2i(0,0,32,32),1,func(): return false)
 check(complete_images[1].get_pixel(63,32).a>0.99,"a real finite-island coast is preserved with a distinct cache key")
 # Check the delivered pixels on the far side of the chunk boundary.
 var span = Rect2i(31, 14, 34, 4)
 var missing = partial.build(span, 1, func(): return false)[1]
 var coast = complete.build(span, 1, func(): return false)[1]
 check(missing.get_pixel(5,3).a == 0.0, "unreceived procedural terrain remains unknown")
 check(coast.get_pixel(5,3) == Color(1,0,0,1), "omitted finite-island chunks are open ocean")
 check(coast.get_pixel(64,3).a == 1.0 and coast.get_pixel(65,3).a == 0.0 and coast.get_pixel(66,3).a == 0.0,
       "stencils beyond the finite-world boundary remain void")
 var joined = source.duplicate()
 joined[Vector2i.RIGHT]={"terrain":land.terrain,"objects":{},"source_id":"surface-test-neighbour","source_revision":0}
 var joined_images = OverviewSurface.new(joined,visuals,ink,mask).build(Rect2i(0,0,32,32),1,func(): return false)
 check(joined_images[1].get_pixel(63,32).a>0.99 and joined_images[1].get_pixel(63,32).r<0.01,"newly known adjacent land joins without a coast strip")
 var pools = WorldChunkData.new()
 for y in range(10,22):
  for x in range(10,22): pools.water_bodies[y*32+x] = WorldTypes.WaterBody.POND
 var water = {Vector2i.ZERO:{"terrain":pools.terrain,"objects":{},"water_bodies":pools.water_bodies}}
 for step in [1,2]:
  var stencil = OverviewSurface.new(water,visuals,ink,mask,32).build(Rect2i(0,0,32,32),step,func(): return false)[1]
  var fresh = stencil.get_pixel(32/step,32/step)
  var salt = stencil.get_pixel(8/step,8/step)
  check(fresh.r > 0.99 and fresh.g > 0.99 and salt.r > 0.99 and salt.g < 0.01,"overview separates pond and sea pigment even in one chunk")
 var preview = OverviewMapJob.new()
 preview.bounds = Rect2i(0,0,32,16)
 preview.stride = 1
 preview.chunks = source
 preview.preview_only = true
 preview.build()
 check(preview.island_survey.is_empty() and preview.image.get_pixel(16,8).a > 0.5,"tile-only preview keeps its empty survey and known land")
 var paved = source.duplicate(true)
 paved[Vector2i.ZERO].objects[Vector3i(16,16,WorldTypes.Layer.FLOOR)] = WorldTypes.Tile.CLEAN_FLOOR
 paved[Vector2i.ZERO].source_revision = 1
 var paved_images = OverviewSurface.new(paved,visuals,ink,mask).build(Rect2i(0,0,32,32),1,func(): return false)
 check(paved_images[0].get_data()==partial_images[0].get_data() and paved_images[1].get_data()==partial_images[1].get_data(),"separate architecture never leaks masonry colour into the filtered terrain stencil")
 print("OVERVIEW_SURFACE_RESULT: ","PASS" if failures==0 else "FAIL","; unknown land stencil and finite ocean semantics")
 quit(int(failures>0))

# Place every four-corner material combination across signed chunk boundaries.
# Each block contributes four texels, including two different water bodies.
func _check_atlas(visuals: TileVisuals, ink: Image, mask: Image) -> void:
 const T = WorldTypes.Tile
 const tiles = [T.WATER, T.LAND, T.MUD, T.SAND]
 var source = {}
 var first = Vector2i(-15, -15)
 var samples = []
 for code in 256:
  var p = first + Vector2i(code % 16, code / 16) * 2
  var corners = []
  for bit in 4:
   var tile = tiles[(code >> (bit * 2)) & 3]
   corners.append(tile)
   var point = p + Vector2i(bit % 2, bit / 2)
   var owner = WorldData.chunk_at(point)
   if not source.has(owner):
    var chunk = WorldChunkData.new()
    source[owner] = {"terrain":chunk.terrain, "water_bodies":chunk.water_bodies}
   var local = point - owner * 32
   var at = local.y * 32 + local.x
   source[owner].terrain[at] = tile
   if bit % 2: source[owner].water_bodies[at] = WorldTypes.WaterBody.POND
  var key = visuals.terrain_key(corners[0], corners[1], corners[2], corners[3])
  samples.append(visuals.material_region(key, p))
 var images = OverviewSurface.new(source, visuals, ink, mask).build(Rect2i(first,Vector2i(32,32)),1,func(): return false)
 var mismatches = 0
 for code in 256:
  for bit in 4:
   var delta = Vector2i(bit % 2, bit / 2)
   var from_atlas = Vector2i(samples[code].position) + Vector2i(2,2) + delta * 4
   var at = Vector2i(code % 16, code / 16) * 4 + Vector2i.ONE + delta
   var paint = ink.get_pixelv(from_atlas)
   var weights = mask.get_pixelv(from_atlas)
   var water = paint.is_equal_approx(visuals.water_color)
   var habitat = (weights.r > 0.5 or weights.g > 0.1) and weights.a < 0.01
   var channels = Color(float(water), float(water and bit % 2 != 0), float(habitat), 1.0)
   if weights.r > 0.5: paint = IslandGround.PALETTE[0]
   mismatches += int(images[0].get_pixelv(at).to_rgba32() != paint.to_rgba32())
   mismatches += int(images[1].get_pixelv(at) != channels)
 check(mismatches == 0, "signed atlas quadrants differ at %d samples" % mismatches)
