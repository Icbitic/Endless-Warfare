extends SceneTree

const ChartSites = preload("res://core/rendering/chart_sites.gd")
const SiteSurvey = preload("res://core/rendering/chart_site_survey.gd")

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

# Seed 18, outer polar archipelago -64:-15. Test both sides of a real
# shoreline outside the old world bounds, down to the playable cells.
func check_shoreline() -> void:
	var area = Rect2i(-781312, -182784, 896, 768)
	for step in [1, 2, 4, 8, 16, 32, 64, 128]:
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
		var channel = (Vector2i(-781248, -182144)-area.position)/step
		var shelf = (Vector2i(-780912, -182464)-area.position)/step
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
	pages = MapPages.new()
	pages.network = link
	link.sent.clear()
	pages.collect(Rect2i(0,0,327680,32768),256,{},true)
	check(link.sent.size() == MapPages.SURVEY_PENDING, "global survey reserves capacity for the current camera")
	pages.collect(Rect2i(0,0,256,128),1,{})
	check(link.sent.size() == MapPages.MAX_PENDING and link.sent[-1].step == 1 and link.sent[-2].step == 1,
		"two local pages can start before the first global response")
	pages = MapPages.new()
	pages.network = link
	link.sent.clear()
	pages._store(Vector3i(1,0,4),PackedByteArray())
	pages.predict(Rect2i(0,0,512,1024),Vector2i(12,1),4)
	check(link.sent.size() == 1 and link.sent[0].coords == [1,1], "a diagonal drag skips cached pages on its leading edge")
	link.free()

func check_archive() -> void:
	var pages = MapPages.new()
	pages.archive_dir = "user://"
	for step in [MapPages.SITES, MapPages.TOWNS, MapPages.ISLANDS, MapPages.EXHIBIT, 1, 4, 8, 16, 128]:
		check(pages._path(Vector3i(0, 0, step)).is_empty(), "only geography common to all local layouts can be archived")
	pages.seed_value = 12345
	pages.geography_id = "new"
	var key = Vector3i(-24, 5, 256)
	var path = "user://survey_test_%d.chart" % OS.get_process_id()
	var bytes = PackedByteArray()
	bytes.resize(128*128*6)
	# A generation 59 survey remains valid through the settlement update.
	var record = {"source":"11:59:12345:new:256:-24:5", "size":bytes.size(),
		"hash":ChunkCodec._hash(bytes), "data":Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))}
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(record))
	file.close()
	pages.seed_value += 1
	check(not pages._read(key,path), "a chart cannot follow a different seed")
	pages.seed_value -= 1
	pages.geography_id = "pinned"
	check(not pages._read(key,path), "a world with a different seabed or island placement rejects the chart")
	pages.geography_id = "new"
	check(not pages._read(key+Vector3i.RIGHT,path), "a page must match its address")
	check(pages._read(key,path) and pages.fetch(key) == bytes, "matching survey is accepted")
	var stamps = []
	stamps.resize(578)
	stamps.fill("a".repeat(64))
	check(pages.set_survey_keys(stamps) and pages._read(key,path), "exact old archive remains readable")
	var reader = pages.archive_reader()
	var neighbor = key + Vector3i.RIGHT
	record.source = reader._signature(key)
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(record))
	file.close()
	stamps[11*48] = "b".repeat(64)
	pages.geography_id = "changed"
	check(pages.set_survey_keys(stamps) and not pages._read(key,path), "changed region rejects stale chart")
	check(reader._read(key,path) and reader._signature(neighbor) == pages._signature(neighbor),
		"neighbor reuses its archive and worker keeps its own snapshot")
	check(not pages.set_survey_keys(["bad"]), "partial index rejected")
	DirAccess.remove_absolute(path)

func check_partial_archive() -> void:
	var cache = MapPages.new()
	cache.archive_dir = "user://partial_chart_%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(cache.archive_dir)
	var link = PageNetwork.new()
	link.ready_for_commands = true
	cache.network = link
	var cells = PackedByteArray()
	cells.resize(128*128*6)
	var packed = Marshalls.raw_to_base64(cells.compress(FileAccess.COMPRESSION_ZSTD))
	var job = OverviewMapJob.new()
	job.streamed = true
	job.wrapped = true
	job.stride = OverviewMapJob.WORLD_STEP
	job.source = cache
	var span = MapPages.span(job.stride)
	job.bounds = Rect2i(0,0,3*span,span)
	for x in range(2):
		var address = Vector3i(x,0,job.stride)
		var file = FileAccess.open(cache._path(address),FileAccess.WRITE)
		file.store_string(JSON.stringify({"source":cache._signature(address),"size":cells.size(),
			"data":packed,"hash":ChunkCodec._hash(cells) if x == 0 else "corrupt"}))
		file.close()
	# A missing basin must not prevent recovery of the remaining shorelines.
	job.start_survey()
	if job.task_id >= 0: WorkerThreadPool.wait_for_task_completion(job.task_id)
	check(job.finish_archive() and job.pages.keys() == [Vector2i.ZERO] and job.pages[Vector2i.ZERO] == cells,
		"the worker retains only valid pages from a partial survey")
	check(cache.stats().entries == 0 and link.sent.is_empty(), "archive reads leave camera pages and requests alone")
	job.schedule()
	check(link.sent.size() == 1 and link.sent[0].step == MapPages.BASIN,"request a missing basin first")
	job.depths.resize(OverviewMapJob.BAND_SIZE.x * OverviewMapJob.BAND_SIZE.y)
	job.schedule()
	check(link.sent.size() == 3 and link.sent[1].coords == [1,0] and link.sent[2].coords == [2,0],
		"only corrupt and missing coast pages need to be fetched")
	for x in range(2): DirAccess.remove_absolute(cache._path(Vector3i(x,0,job.stride)))
	DirAccess.remove_absolute(cache.archive_dir)
	link.free()

func check_signs() -> void:
	# The middle mark is too near the first one to print. It must not
	# also hide the last one. The whole row straddles a local page seam.
	var cache := MapPages.new()
	var places := PackedByteArray()
	for x in [2000,2050,2100]:
		var bytes := PackedByteArray()
		bytes.resize(MapPages.SITE_BYTES)
		bytes.encode_u16(0, x)
		bytes.encode_u16(2, 300)
		bytes.encode_u16(4, 3000-x)
		bytes[6] = SiteSurvey.Kind.VILLAGE
		bytes[7] = SiteSurvey.Sign.MARKET
		if x == 2000:
			var title := "Inkstone Square".to_ascii_buffer()
			for i in title.size(): bytes[8+i] = title[i]
		places.append_array(bytes)
	cache._store(Vector3i(0,0,MapPages.TOWNS),places)
	var split := MapPages.SITE_BYTES
	cache._store(Vector3i(0,0,MapPages.SITES),places.slice(0,split))
	var east := places.slice(split)
	for i in range(0,east.size(),split): east.encode_u16(i,east.decode_u16(i)-2048)
	cache._store(Vector3i(1,0,MapPages.SITES),east)
	var local := SiteSurvey.new()
	local.bounds = Rect2i(1700,100,600,400)
	var broad := SiteSurvey.new()
	broad.closest = SiteSurvey.Kind.RUIN
	broad.bounds = local.bounds
	check(local.poll(cache) and broad.poll(cache) and local.places == broad.places, "the same town has one name across the page and scale boundaries")
	var sites := ChartSites.new()
	root.add_child(sites)
	sites._source = cache
	sites._adopt(local)
	sites.scale = Vector2.ONE/WorldTypes.CELL_SIZE
	sites.sync(local.bounds,local.bounds.position,1200,1.0,true,false)
	var marks := sites._marks
	check(marks.size() == 3 and marks[0].visible and not marks[1].visible and marks[2].visible, "an occluded market leaves room for a visible neighbour")
	check(marks[0].caption.text == "Inkstone Square" and not marks[1].caption, "only the main district carries the name")
	var main := marks[0]
	sites._adopt(broad)
	check(sites._marks[0] == main, "labels survive the handoff without restarting their fade")
	sites.free()

func run() -> void:
	check_signs()
	check_archive()
	check_partial_archive()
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
	var soundings = RenderKernel.new().map_fields(area,1,job.pages).heights
	check(job.basin and job.basin.get_data() == soundings.to_byte_array(),
		"the outgoing detail sheet keeps the measured depths for the chart blend")
	check(compare(job, pages.chunks(area)) == 0, "map and native chunks agree on every cell")
	var cache = MapPages.new()
	check(MapPages.key(Vector2i(-7,2),MapPages.NAMES) == Vector3i(0,0,MapPages.NAMES),
		"one names page is shared across the date line")
	check(MapPages._valid_size(MapPages.NAMES,36) and not MapPages._valid_size(MapPages.NAMES,35)
		and not MapPages._valid_size(MapPages.NAMES,0), "reject truncated or empty gazetteer")
	for step in [MapPages.SITES,MapPages.TOWNS]:
		check(MapPages._valid_size(step,24) and not MapPages._valid_size(step,20),
			"marker records must carry the sign and the name")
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
