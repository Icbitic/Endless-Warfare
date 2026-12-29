extends SceneTree

class PageNetwork extends ClientNetwork:
	var sent: Array[Dictionary] = []
	func send(message: Dictionary) -> bool:
		sent.append(message)
		return true

var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_COVERAGE: "+message)

func compare(job: OverviewMapJob, source: Dictionary) -> int:
	var mismatch = 0
	for y in range(job.bounds.size.y):
		for x in range(job.bounds.size.x):
			var point = job.bounds.position + Vector2i(x, y)
			var coords = WorldData.chunk_at(point)
			var local = point - coords * WorldTypes.CHUNK_SIZE
			var actual = false
			if source.has(coords):
				actual = source[coords].terrain[local.y * WorldTypes.CHUNK_SIZE + local.x] != WorldTypes.Tile.WATER
			mismatch += int((job.image.get_pixel(x, y).a > 0.5) != actual)
	return mismatch

# One rock shelf and the channel beside it used to swap as the chart handed
# off to local terrain. Keep the same world coordinates through both paths.
func check_shoreline() -> void:
	var area = Rect2i(365824, -52160, 896, 768)
	for step in [1, 2, 4, 8, 16, 32, 64]:
		var job = OverviewMapJob.new()
		job.bounds = area
		job.streamed = true
		job.stride = step
		job.seed_value = 18
		job.preview_only = true
		var snapshot = RegionFixture.new(18)
		if step >= 16: job.depths = snapshot.fetch(Vector3i.ZERO)
		snapshot.collect(area, 1 if step <= 2 else step, job.pages)
		job.build()
		var channel = (Vector2i(366059, -51661)-area.position)/step
		var shelf = (Vector2i(366531, -51871)-area.position)/step
		check(job.image.get_pixelv(channel).a < 0.5, "channel remains water at stride %d" % step)
		check(job.image.get_pixelv(shelf).a > 0.5, "shelf remains land at stride %d" % step)

func check_prefetch() -> void:
	var pages = MapPages.new()
	var link = PageNetwork.new()
	link.ready_for_commands = true
	pages.network = link
	var view = Rect2i(96, 0, 32, 32)
	pages.prefetch(Rect2i(0,0,1024,1024),4)
	pages.prefetch(Rect2i(0,0,1024,1024),4)
	check(link.sent.size() == 1 and link.sent[0].step == 4,"zoom prefetch uses a single spare slot")
	pages = MapPages.new()
	pages.network = link
	link.sent.clear()
	pages.predict(view, Vector2i.ZERO, 1)
	check(link.sent.is_empty(), "no speculative requests while stationary")
	pages.predict(view, Vector2i.RIGHT, 1)
	check(link.sent.size() == 1 and link.sent[0].coords == [1, 0], "pan prefetch crosses the east edge")
	pages.predict(view, Vector2i.DOWN, 1)
	pages.fetch(Vector3i(1, 0, 1))
	check(link.sent.size() == 1, "speculation yields and demand shares a pending request")
	var result = {}
	check(not pages.collect(Rect2i(0, 0, 1024, 128), 1, result), "unreceived pages cannot signal coverage")
	check(link.sent.size() == MapPages.MAX_PENDING, "requests have a hard in-flight cap")
	var first = link.sent[0]
	var cells = PackedByteArray()
	cells.resize(128*128*12)
	var value = {"size":cells.size(), "hash":ChunkCodec._hash(cells),
		"data":Marshalls.raw_to_base64(cells.compress(FileAccess.COMPRESSION_ZSTD))}
	var response = {"id":first.id, "value":value, "ok":true}
	check(pages.receive(response) and not pages.receive(response), "only the first matching reply is accepted")
	var wrapped = MapPages.key(Vector2i(WorldGeography.CIRCUMFERENCE/128 + 1, 0), 1)
	check(pages.fetch(wrapped) == cells and link.sent.size() == MapPages.MAX_PENDING,
		"wrapping the same page reuses its cached payload")
	link.free()

func run() -> void:
	check_prefetch()
	check_shoreline()
	var pages = RegionFixture.new(99)
	var center = pages.home()
	var area = Rect2i(center-Vector2i.ONE*64, Vector2i.ONE*128)
	var job = OverviewMapJob.new()
	job.bounds = area
	job.stride = 1
	job.streamed = true
	job.preview_only = true
	job.seed_value = 99
	check(pages.collect(area, 1, job.pages), "snapshot covers the entire view")
	job.build()
	check(compare(job, pages.chunks(area)) == 0, "map and native chunks agree on every cell")
	var cache = MapPages.new()
	var address = Vector3i(0, 0, MapPages.SITES)
	var record = {"size":0, "hash":ChunkCodec._hash(PackedByteArray()), "data":""}
	check(cache._install(address, record), "zero settlements is a valid survey")
	record.hash = "bogus"
	check(not cache._install(address, record), "bad fingerprint rejected")
	check(not cache._install(Vector3i(0, 0, 4), record), "bad count rejected")
	for i in range(MapPages.MAX_ENTRIES+1):
		cache._store(Vector3i(i, 1, MapPages.SITES), PackedByteArray())
	check(cache._cache.size() == MapPages.MAX_ENTRIES and cache.fetch(address) == null, "oldest pages evicted")
	var payload = PackedByteArray()
	payload.resize(128*128*12)
	for i in range(300): cache._store(Vector3i(i, 0, 1), payload)
	check(cache._bytes <= MapPages.LIMIT and cache.fetch(Vector3i(0, 0, 1)) == null, "byte budget enforced")
	print("OVERVIEW_COVERAGE_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(int(failures>0))
