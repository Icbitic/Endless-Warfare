extends SceneTree
var failures = 0
func _initialize(): call_deferred("run")
func check(value: bool, message: String):
 if not value:
  failures += 1
  push_error("OVERVIEW_WORKER: "+message)
func run():
 var profile = TerrainGenerationProfile.new()
 var region = ArchipelagoAtlas.archipelago(Vector2i.ZERO,99,profile)
 var kernels = [TerrainKernel.new(),TerrainKernel.new(),TerrainKernel.new(),TerrainKernel.new()]
 for batch in range(12):
  var results = []
  results.resize(4)
  var action = func(index):
   var origin = region.center + Vector2i(index*11,batch*13)-Vector2i(1024,768)
   var data: Dictionary = kernels[index].call("overview_preview",origin,Vector2i(128,96),16,99,[region],profile.snapshot(),OverviewLandscape.TREE_SCALE)
   results[index] = data.fields.size() if not data.is_empty() else -1
  var task = WorkerThreadPool.add_group_task(action,4,4)
  while not WorkerThreadPool.is_group_task_completed(task): await process_frame
  WorkerThreadPool.wait_for_group_task_completion(task)
  for size in results: check(size == 128*96,"concurrent native resource construction completes")
 print("OVERVIEW_WORKER ","PASS" if failures == 0 else "FAIL"," batches=12 calls=48")
 quit(0 if failures == 0 else 1)
