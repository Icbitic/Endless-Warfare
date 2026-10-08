class_name TerrainRegionJob
extends RefCounted

var coords: Vector2i
var size: int
var seed_value: int
var profile: TerrainGenerationProfile
var content: ContentRegistry
var epoch: int
var task_id: int = -1
var result: Dictionary = {}

func run() -> void:
	result = ProceduralTerrain.generate_region(coords, size, seed_value, profile, content)
