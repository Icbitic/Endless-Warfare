class_name WorldMapSummary
extends RefCounted

# Server edits have a separate lifetime from disposable terrain snapshots.
# Only a complete, revision-consistent page traversal is published.
var bounds: Rect2i
var records = PackedInt32Array()
var token: String = ""
var revision: int = 0
static var _patch_cache = GenerationCache.new(1000000,func(_value): return 1024)

func install(area: Rect2i, values: PackedInt32Array, source_token: String) -> bool:
	var changed = bounds != area or records != values
	bounds = area
	records = values
	token = source_token
	if changed: revision += 1
	return changed

static func overlay(chunks: Dictionary, values: PackedInt32Array, view: Rect2i, seed_value: int, profile: TerrainGenerationProfile, cancelled: Callable) -> void:
	var grouped = {}
	for offset in range(0,values.size(),4):
		var cell = Vector2i(values[offset],values[offset+1])
		if not view.grow(8).has_point(cell): continue
		var coords = WorldData.chunk_at(cell)
		# Loaded terrain may be newer than this summary and always takes priority.
		if chunks.has(coords): continue
		if not grouped.has(coords): grouped[coords] = PackedInt32Array()
		var edits: PackedInt32Array = grouped[coords]
		edits.append_array(values.slice(offset,offset+4))
		grouped[coords] = edits
	for coords: Vector2i in grouped:
		if cancelled.call(): return
		var edits: PackedInt32Array = grouped[coords]
		var identity = JSON.stringify([seed_value,profile.snapshot(),coords,edits])
		chunks[coords] = _patch_cache.get_or_build(identity,func():
			var source = OceanTerrain.generate_chunk(coords,seed_value,profile,ContentCatalog.built_in())
			for offset in range(0,edits.size(),4):
				source.set_cell(Vector2i(edits[offset],edits[offset+1])-coords*32,edits[offset+2],edits[offset+3])
			var result = {"terrain":source.terrain,"objects":source.objects,"elevation":source.elevation,
				"settlement":source.settlement, "water_bodies":source.water_bodies,"landform_height":source.landform_height,
				"source_id":identity,"source_revision":0}
			GenerationCache.freeze(result)
			return result)
