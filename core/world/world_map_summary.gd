class_name WorldMapSummary
extends RefCounted

# Server edits have a separate lifetime from disposable terrain snapshots.
# Only a complete, revision-consistent page traversal is published.
var bounds: Rect2i
var records = PackedInt32Array()
var token: String = ""
var revision: int = 0

func install(area: Rect2i, values: PackedInt32Array, source_token: String) -> bool:
	# Moving the query window changes its coverage and token. Only a
	# different set of edits changes the pixels over the baseline pages.
	var changed = records != values
	bounds = area
	records = values
	token = source_token
	if changed: revision += 1
	return changed

# Each map job expands base pages into private chunks. Apply committed
# edits before merging the newer, immutable local subscriptions.
static func overlay(chunks: Dictionary, values: PackedInt32Array, view: Rect2i) -> void:
	var changed = {}
	for offset in range(0,values.size(),4):
		var cell = Vector2i(values[offset],values[offset+1])
		if not view.has_point(cell): continue
		var coords = WorldData.chunk_at(cell)
		if not changed.has(coords):
			var chunk = WorldChunkData.new()
			if chunks.has(coords):
				var base = chunks[coords]
				chunk.terrain = base.terrain
				chunk.objects.assign(base.objects)
				chunk.water_bodies = base.water_bodies
				chunk.elevation = base.elevation
				chunk.settlement = base.settlement
			changed[coords] = chunk
		changed[coords].set_cell(cell-coords*32,values[offset+2],values[offset+3])
	for coords in changed:
		var chunk: WorldChunkData = changed[coords]
		chunks[coords] = {"terrain":chunk.terrain,"objects":chunk.objects,"water_bodies":chunk.water_bodies,
			"elevation":chunk.elevation,"settlement":chunk.settlement}
