extends SceneTree
var failures = 0
func _initialize(): call_deferred("run")
func check(value: bool, message: String):
 if not value:
  failures += 1
  push_error("OVERVIEW_WORKER: "+message)
func run():
 var raw = PackedByteArray()
 raw.resize(128 * 128 * 6)
 var kernels = [RenderKernel.new(),RenderKernel.new(),RenderKernel.new(),RenderKernel.new()]
 for batch in range(12):
  var results = []
  results.resize(4)
  var action = func(index):
   var data: Dictionary = kernels[index].map_fields(Rect2i(0,0,128*16,96*16),16,{Vector2i.ZERO:raw})
   results[index] = data.heights.size() if not data.is_empty() else -1
  var task = WorkerThreadPool.add_group_task(action,4,4)
  while not WorkerThreadPool.is_group_task_completed(task): await process_frame
  WorkerThreadPool.wait_for_group_task_completion(task)
  for size in results: check(size == 128*96,"concurrent native resource construction completes")
 print("OVERVIEW_WORKER ","PASS" if failures == 0 else "FAIL"," batches=12 calls=48")
 quit(0 if failures == 0 else 1)
