class_name MeshObjectLibrary
extends RefCounted

# Asset-authored 3D parts share the same logical cells as sprite objects. Load
# once from a validated resource. Island workers only consume immutable spawn data.
const CATALOG = "res://asset/vegetation/mesh-catalog.res"
var presets: Dictionary = {}
var batches: Array[Dictionary] = []
var materials: Array[ShaderMaterial] = []
var named_materials: Dictionary = {}
var canopy_neighbours: CanopyNeighbours
var lightloom_entries: Array[Dictionary] = []
var crown_shadows: Dictionary
# Adult tree entries stay separate for the woodland overview and asset contract.
var detail_lightloom_entries: Array[Dictionary] = []
var details_enabled: bool = true
var island_details_enabled: bool = true
var leaf_litter_level: int = 2
var detail_kinds: PackedStringArray = []
var valid = false
var grass_mesh: ArrayMesh
var shrub_mesh: ArrayMesh
var shrub_atlas: Image
var prop_batch = WoodlandPropBatch.new()
var _uniform_names: Dictionary[Shader,Array] = {}

func _init() -> void:
	var catalog = ResourceLoader.load(CATALOG, "", ResourceLoader.CACHE_MODE_IGNORE) as MeshObjectCatalog
	if catalog == null or catalog.format_version != MeshObjectCatalog.VERSION:
		push_error("Missing or invalid mesh resource. Export the Aseprite files with python3 tools/export_art.py.")
		return
	var data = catalog.data
	presets = data.presets
	batches.assign(data.batches)
	materials.assign(data.materials)
	named_materials = data.named_materials
	lightloom_entries.assign(data.lightloom_entries)
	crown_shadows = data.crown_shadows
	GenerationCache.freeze(crown_shadows)
	for entry in lightloom_entries: GenerationCache.freeze(entry.overview_crowns)
	detail_lightloom_entries.assign(data.detail_lightloom_entries)
	detail_kinds = data.detail_kinds
	grass_mesh = data.grass_mesh
	shrub_mesh = data.shrub_mesh
	shrub_atlas = data.shrub_atlas
	prop_batch.sources.assign(data.prop_sources)
	prop_batch.material = data.prop_material
	prop_batch.shadow_material = data.prop_shadow_material
	GenerationCache.freeze(presets)
	named_materials.make_read_only()
	batches.make_read_only()
	materials.make_read_only()
	canopy_neighbours = CanopyNeighbours.new(presets, true, 4.0)
	valid = true

# The shader interface is shared by many species and chunks. Reflect it
# once per catalogue. Values themselves remain live on each material.
func uniform_names(shader: Shader) -> Array:
	if not _uniform_names.has(shader):
		var names: Array[StringName] = []
		for uniform in shader.get_shader_uniform_list():
			names.append(uniform.name)
		_uniform_names[shader] = names
	return _uniform_names[shader]

func copy_material(source: ShaderMaterial, shader: Shader = null) -> ShaderMaterial:
	# Explicitly copy cached uniforms even before the first renderer compile.
	var material = ShaderMaterial.new()
	material.shader = shader if shader else source.shader
	for key in uniform_names(source.shader):
		var value = source.get_shader_parameter(key)
		if value != null:
			material.set_shader_parameter(key, value)
	return material
