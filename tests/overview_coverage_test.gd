extends SceneTree

var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
 if not value:
  failures += 1
  push_error("OVERVIEW_COVERAGE: "+message)
func snapshot(world: WorldData) -> Dictionary:
 var result = {}
 for coords in world.chunks:
  var c=world.chunks[coords]
  result[coords]={"terrain":c.terrain,"objects":c.objects,"elevation":c.elevation,"water_bodies":c.water_bodies,"landform_height":c.landform_height}
 return result
func compare(job: OverviewMapJob, source: Dictionary) -> int:
 var mismatch=0
 for y in range(job.bounds.size.y):
  for x in range(job.bounds.size.x):
   var point=job.bounds.position+Vector2i(x,y)
   var coords=WorldData.chunk_at(point)
   var local=point-coords*32
   var actual=false
   if source.has(coords):actual=source[coords].terrain[local.y*32+local.x]!=WorldTypes.Tile.WATER
   mismatch+=int((job.image.get_pixel(x,y).a>0.5)!=actual)
 return mismatch
# One rock shelf and the channel beside it used to swap as the chart handed
# off to local terrain. Keep the same world coordinates through both paths.
func check_shoreline() -> void:
 var area = Rect2i(365824,-52160,896,768)
 for step in [1,2,4,8,16,32,64]:
  var job = OverviewMapJob.new()
  job.bounds = area
  job.procedural = true
  job.climate = true
  job.seed_value = 18
  job.climate_seed = 18
  job.profile = TerrainGenerationProfile.new()
  job.stride = step
  job.build()
  var channel = (Vector2i(366059,-51661)-area.position)/step
  var shelf = (Vector2i(366531,-51871)-area.position)/step
  check(job.image.get_pixelv(channel).a < 0.5,"channel remains water at stride %d" % step)
  check(job.image.get_pixelv(shelf).a > 0.5,"shelf remains land at stride %d" % step)

func check_charts() -> void:
 var path = "user://chart-test-%d" % Time.get_ticks_usec()
 if DirAccess.make_dir_absolute(path) != OK:
  check(false,"temporary chart folder")
  return
 var job = OverviewMapJob.new()
 job.procedural = true
 job.profile = TerrainGenerationProfile.new()
 job.seed_value = 18
 job.bounds = Rect2i(-32768,-32768,65536,65536)
 job.stride = 128
 job.archive_dir = path
 job.build()
 var relief = job.image.get_data()
 var ink = job.contours.get_data()
 var files = DirAccess.get_files_at(path)
 check(files.size() > 1 and job.image.get_used_rect().has_area(),"survey saved multiple regions")
 OverviewMapJob.chart_cache.clear()
 job.build()
 check(job.image.get_data() == relief and job.contours.get_data() == ink,"reopened chart retains land, sea and ink")
 var plan = WorldRegionPlanner.query(job.bounds,job.seed_value,job.profile)[0]
 var file = path.path_join(plan.id.replace(":","_") + ".chart")
 var key = job._chart_key(plan)
 var archive = OverviewMapJob.Archive
 var levels = archive.read(file,key,plan.bounds)
 check(levels.size() == 5,"one cached survey carries all five zoom levels")
 for step in levels:
  check(levels[step].size() == archive.span(plan.bounds,step).get_area()*4,"stored survey fits the sampled grid")
 check(archive.read(file,key+"!",plan.bounds).is_empty(),"different world or profile cannot reuse chart")
 var bytes = FileAccess.get_file_as_bytes(file)
 if not bytes.is_empty():
  bytes[bytes.size()-1] ^= 1
  var broken = FileAccess.open(file,FileAccess.WRITE)
  broken.store_buffer(bytes)
  broken.close()
  check(archive.read(file,key,plan.bounds).is_empty(),"damaged chart is ignored")
  OverviewMapJob.chart_cache.clear()
  job.build()
  check(job.image.get_data() == relief and archive.read(file,key,plan.bounds) == levels,"missing survey is rebuilt from geography")
 # A cold opening survey must agree with the serial regional chart, even
 # when workers finish out of order. Start with an empty in-memory cache.
 job.stride = OverviewMapJob.WORLD_STEP
 job.build()
 relief = job.image.get_data()
 ink = job.contours.get_data()
 OverviewMapJob.chart_cache.clear()
 for name in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(name))
 job.wrapped = true
 job.build()
 check(job.chart_progress() == 1.0 and job.image.get_data() == relief and job.contours.get_data() == ink,
  "parallel chart matches serial land, sea and contours")
 check(DirAccess.get_files_at(path) == files,"cold survey emits only the same chart addresses")
 for name in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(name))
 check(DirAccess.remove_absolute(path) == OK,"temporary chart folder removed")

func run() -> void:
 var fixture=IslandFixture.create(99,null,true)
 var finite=OverviewMapJob.new()
 finite.bounds=Rect2i(64,160,192,128)
 finite.stride=1
 finite.preview_only=true
 finite.finite_size=fixture.world.map_size
 finite.chunks=snapshot(fixture.world)
 finite.build()
 var finite_mismatch=compare(finite,finite.chunks)
 check(finite_mismatch==0,"finite loading coverage preserves every known land/water cell")
 var procedural=OverviewMapJob.new()
 procedural.bounds=Rect2i(WorldData.chunk_at(fixture.recipe.bounds.position+Vector2i(160,225))*32-Vector2i.ONE*32,Vector2i.ONE*96)
 procedural.stride=1
 procedural.procedural=true
 procedural.preview_only=true
 procedural.seed_value=99
 procedural.profile=TerrainGenerationProfile.new()
 procedural.chunks={}
 procedural.build()
 var authoritative=OceanTerrain.generate_area(procedural.bounds,99,procedural.profile,ContentCatalog.built_in()).chunks
 var procedural_mismatch=compare(procedural,authoritative)
 check(procedural_mismatch==0,"close loading coverage uses final composed coast/pond geometry before chunks arrive")
 # A received terrain edit overrides the generated geometry in the provisional
 # surface as well; loading coverage cannot paint over an authoritative edit.
 var edited=authoritative.keys()[0]
 var land=WorldChunkData.new()
 land.terrain.fill(WorldTypes.Tile.LAND)
 procedural.chunks={edited:{"terrain":land.terrain}}
 procedural.build()
 var first=edited*32-procedural.bounds.position
 check(procedural.image.get_pixelv(first+Vector2i(16,16)).a>0.5,"authoritative tile overrides participate in provisional coverage")
 # The wide map reads aligned ocean samples directly from the same lattice
 # as detailed, interpolated terrain. Test negative coordinates as well.
 var kernel=TerrainKernel.new()
 var corner=Vector2i(-1024,-1024)
 var sparse=kernel.seabed_grid(corner,Vector2i(5,5),99,[],32)
 var dense=kernel.seabed_grid(corner,Vector2i(129,129),99,[],1)
 for y in range(5):
  for x in range(5):
   check(sparse[y*5+x]==dense[y*32*129+x*32],"map and detailed ocean samples agree")
 check(sparse[0]<-256.0,"deep water retains its full elevation")
 var chart=OverviewMapJob.new()
 chart.bounds=Rect2i(-12288,-12288,24576,24576)
 chart.stride=128
 chart.procedural=true
 chart.seed_value=99
 chart.profile=TerrainGenerationProfile.new()
 var regions_before=WorldRegions.stats().builds
 chart.build()
 var relief=chart.image.get_data()
 var builds=OverviewMapJob.chart_cache.stats().builds
 check(not chart.image.is_empty() and chart.image.get_used_rect().has_area(),"regional relief is visible")
 chart.bounds.position.x+=WorldGeography.CIRCUMFERENCE
 chart.build()
 check(chart.image.get_data()==relief,"regional relief wraps with the world")
 check(OverviewMapJob.chart_cache.stats().builds==builds,"wrapped views reuse the same relief")
 check(WorldRegions.stats().builds==regions_before,"regional chart avoids detailed terrain generation")
 check_charts()
 check_shoreline()
 print("OVERVIEW_COVERAGE_RESULT: ","PASS" if failures==0 else "FAIL","; finite_mismatches=",finite_mismatch," procedural_mismatches=",procedural_mismatch)
 quit(int(failures>0))
