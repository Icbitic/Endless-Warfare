class_name CanopyNeighbours
extends RefCounted

# Close crown volumes can lie inside the receiver's own shadow-probe exit.
# Compile just these neighbours into object-local ellipsoids. The GPU traces
# the skipped segment; ordinary shadow maps still handle everything beyond it.
# Shared row stride with canopy_neighbour_row in canopy_trace.gdshaderinc.
const WIDTH = 1024
const PROBE_MARGIN = 2.0
var halo: Vector2i
var enabled: bool = true
var probe_margin: float = PROBE_MARGIN

func _init(presets: Dictionary, active: bool = true, margin: float = PROBE_MARGIN) -> void:
	enabled = active
	probe_margin = margin
	var extent = 0.0
	for preset: Dictionary in presets.values():
		for variant: Dictionary in preset.variants:
			var scale_value: float = variant.scale.y * maxf(preset.presentation_scale.x, preset.presentation_scale.z)
			var bounds: AABB = variant.neighbour.bounds
			var reach = Vector2(maxf(absf(bounds.position.x), absf(bounds.end.x)),
				maxf(absf(bounds.position.z), absf(bounds.end.z))).length()
			var anchor: Vector2 = preset.anchor * Vector2(1.0, FoliageChunkBuilder.GROUND_SCALE)
			if String(variant.get("family","")).begins_with("detail:"):
				anchor.x += float(MeshObjectBuilder.DETAIL_SCATTER_PIXELS) / WorldTypes.PIXELS_PER_UNIT
			extent = maxf(extent, (reach + probe_margin) * scale_value + anchor.length())
	halo = Vector2i(ceili(extent * 2.0 / WorldTypes.CELL_SIZE),
		ceili(extent * 2.0 / (WorldTypes.CELL_SIZE * FoliageChunkBuilder.GROUND_SCALE)))
	assert(halo.x <= WorldTypes.CHUNK_SIZE, "Neighbour shadow dependencies fit the captured chunk halo")

static func compile(probe: Dictionary, contour: float) -> Dictionary:
	var ellipsoids: Array[Transform3D] = []
	var bounds = AABB()
	for index in range(probe.count):
		var p: Vector4 = probe.centers[index]
		var r: Vector4 = probe.radii[index]
		var center = Vector3(p.x, p.y, p.z)
		var radius = Vector3(r.x, r.y, r.z)
		var box = AABB(center - radius, radius * 2.0)
		bounds = box if index == 0 else bounds.merge(box)
		# The closed canopy mesh scallops inward by [0, contour]. Its average
		# surface is a closer fit than the enclosing probe used to exit self.
		if index < probe.count - 2:
			radius = (radius - Vector3.ONE * contour * 0.5).max(Vector3.ONE * 0.5)
		ellipsoids.append(Transform3D(Basis.from_scale(radius), center))
	ellipsoids.make_read_only()
	var result = {"bounds": bounds, "ellipsoids": ellipsoids}
	result.make_read_only()
	return result

func build(snapshot: WorldData, coords: Vector2i, visuals: TileVisuals, details: Array[Dictionary] = [], layout: MeshObjectBuilder.Layout = null) -> Dictionary:
	if not enabled:
		return {"spans": {}, "values": PackedByteArray(), "width": WIDTH, "height": 0}
	if layout == null: layout = MeshObjectBuilder.Layout.new(visuals, snapshot, coords, snapshot.world_seed)
	var origin = coords * WorldTypes.CHUNK_SIZE
	var area = Rect2i(origin - halo, Vector2i.ONE * WorldTypes.CHUNK_SIZE + halo * 2)
	for owner: Vector2i in snapshot.chunks:
		var chunk: WorldChunkData = snapshot.chunks[owner]
		var base = owner * WorldTypes.CHUNK_SIZE
		for entry: Vector3i in chunk.objects:
			if not visuals.mesh_layers.has(entry.z):
				continue
			var cell = base + Vector2i(entry.x, entry.y)
			if not area.has_point(cell):
				continue
			layout.plant(cell, entry.z, chunk.objects[entry])
	var layers = visuals.mesh_layers.duplicate()
	if not details.is_empty():
		layers.append(WoodlandDetails.LAYER)
		for detail: Dictionary in details:
			if area.has_point(detail.cell): layout.detail(detail)
	var field = TerrainKernel.new().canopy_field(layout.roots, origin, halo, layers, probe_margin, WIDTH)
	assert(not field.is_empty(), "Neighbour field exceeds supported atlas size")
	return field
