extends RefCounted

# Prepare Godot resources once at export. All visible colour comes directly
# from the imported PNGs. World workers only see the saved immutable data.
const SCHEMA_VERSION = 3
const PATH = "res://asset/vegetation/mesh-objects.json"
const ShadowGeometry = preload("res://core/rendering/ellipsoid_shadow_geometry.gd")
const LightloomGeometry = preload("res://core/rendering/lightloom_tree_geometry.gd")
const OverviewCrowns = preload("res://tools/art/crown_lod.gd")
var presets: Dictionary = {}
var batches: Array[Dictionary] = []
var materials: Array[ShaderMaterial] = []
var named_materials: Dictionary = {}
var lightloom_entries: Array[Dictionary] = []
var crown_shadows: Dictionary
# Adult tree entries stay separate for the woodland overview and asset contract.
var detail_lightloom_entries: Array[Dictionary] = []
var detail_kinds: PackedStringArray = []
var grass_mesh = GrassMeshBuilder.make_mesh()
var shrub_mesh = ShrubMeshBuilder.make_mesh()
var prop_batch = WoodlandPropBatch.new()
var _analytic_sources := {}

func _init() -> void:
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if plan.get("schema_version") != SCHEMA_VERSION:
		push_error("Unsupported mesh-object catalog schema")
		return
	for id in plan.materials:
		var material = _material(plan.materials[id])
		named_materials[id] = material
		materials.append(material)
	_install_tree_family(plan.tree_family, plan.tree)
	_install_tree_family(plan.regional_tree_family, plan.tree)
	crown_shadows = OverviewCrowns.shadow_plan(lightloom_entries.map(func(entry): return entry.overview_crowns))
	_install_details(plan.woodland_details)
	_install_details(plan.island_details)
	_install_details(plan.biome_details)
	_install_details(plan.settlement_details, "fixture:")
	prop_batch.finish()
	# Atlas positions are known only after all native sizes have been packed.
	for index in _analytic_sources:
		var part := batches[index]
		var source: Dictionary = _analytic_sources[index]
		part.impostor_arrays = ShadowGeometry.compile(source.lobes, prop_batch.sources[source.variant], part.mesh.get_aabb().end.y)
	if prop_batch.material: materials.append(prop_batch.material)
	for part in batches:
		part.static_caster = part.material == named_materials.volume_shadow and part.shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY and part.mesh.get_surface_count() == 1
		# Keep the painted tree volume alongside the static casters. First use on a
		# distant island must never force a readback of the GPU's mesh.
		if part.static_caster or part.role == "shadow":
			part.caster_arrays = part.mesh.surface_get_arrays(0)
		# Reflected silhouette on the fixed 55-degree camera, in mesh units.
		var extent = Vector2.ZERO
		for surface in range(part.mesh.get_surface_count()):
			var vertices: PackedVector3Array = part.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for point in vertices:
				extent.x = maxf(extent.x, absf(point.x))
				extent.y = maxf(extent.y, absf(point.y * 0.5735764364 + point.z * 0.8191520443))
		part.reflection_extent = extent.x + extent.y
	presets.make_read_only()
	named_materials.make_read_only()
	batches.make_read_only()
	materials.make_read_only()

func resource(fingerprint: String) -> MeshObjectCatalog:
	assert(not lightloom_entries.is_empty())
	var result := MeshObjectCatalog.new()
	result.source_fingerprint = fingerprint
	for key in ["presets", "batches", "materials", "named_materials",
			"lightloom_entries", "crown_shadows", "detail_lightloom_entries", "detail_kinds",
			"grass_mesh", "shrub_mesh"]:
		result.data[key] = get(key)
	result.data.shrub_atlas = ShrubMeshBuilder.build_atlas()
	result.data.prop_sources = prop_batch.sources
	result.data.prop_material = prop_batch.material
	result.data.prop_shadow_material = prop_batch.shadow_material
	return result

static func _distribution(weights: Array) -> PackedFloat32Array:
	var limits = PackedFloat32Array()
	var total = 0.0
	for weight in weights:
		assert(weight > 0.0)
		total += weight
	var accumulated = 0.0
	for weight in weights:
		accumulated += weight / total
		limits.append(accumulated)
	limits[-1] = 1.0
	return limits

func _install_tree_family(path: String, definition: Dictionary) -> void:
	var family: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var groups = {}
	for entry: Dictionary in family.variants:
		var key = WorldClimate.tree_preset(entry.get("species", "grove"))
		if not groups.has(key): groups[key] = []
		groups[key].append(entry)
	for key: String in groups:
		var spacing = int(family.get("variant_spacing", {}).get(key, 1))
		_install_trees(key, groups[key], definition, spacing)

func _install_trees(key: String, entries: Array, definition: Dictionary, spacing: int) -> void:
	var preset = {"anchor": Vector2(definition.anchor[0], definition.anchor[1]),
		"halo": Vector2i(definition.halo[0], definition.halo[1]),
		"presentation_scale": Vector3.ONE * LightloomGeometry.DISPLAY_SCALE, "yaw_range": 0.0,
		"variant_spacing": spacing}
	var variants: Array[Dictionary] = []
	var yards: Array[int] = []
	var hills: Array[int] = []
	var harvest: Array[int] = []
	var low: Array[int] = []
	var middle: Array[int] = []
	var tall: Array[int] = []
	var layered := key in ["biome:tropical-subcanopy", "biome:palm"]
	# Four different drawings are needed in every 2×2 stand, diagonals
	# included. The native palm heights split at 27/29 and 40/42 pixels.
	var lower_limit := 27 if key == "biome:palm" else 31
	var upper_limit := 42 if key == "biome:palm" else 43
	var yard_height = 32 if key == "woodland:tree" else 24
	var hill_height = 38 if key == "woodland:tree" else 34
	for entry in entries:
		var bundle: Dictionary = LightloomGeometry.from_sprite(entry.manifest, WorldTypes.CELL_PIXELS)
		var material: ShaderMaterial = bundle.material
		materials.append(material)
		var parts = PackedInt32Array()
		for role in ["leaves", "shadow"]:
			parts.append(batches.size())
			batches.append({"mesh": bundle.visible if role == "leaves" else bundle[role],
				"role": role, "material": material if role == "leaves" else bundle.crown_caster,
				"shadow": GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if role == "leaves" else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY})
		var spawn = {"name": bundle.id, "art": bundle.id, "family": "lightloom",
			"scale": Vector2.ONE, "parts": parts, "contact": bundle.contact,
			"ambient": bundle.ambient, "neighbour": bundle.neighbour}
		spawn.make_read_only()
		variants.append(spawn)
		# Buildings need a narrow silhouette in front. On exposed ground
		# a wind-pruned crown can grow out to the sides.
		var size: Vector2i = bundle.native_size
		if size.x <= 32 and size.y <= yard_height: yards.append(variants.size() - 1)
		if size.y <= hill_height: hills.append(variants.size() - 1)
		if entry.get("crown_accents", false):
			harvest.append(variants.size() - 1)
		elif layered:
			# Classify the original drawings at their authored size. Fruiting
			# crowns remain available for orchard ladders.
			if size.y <= lower_limit: low.append(variants.size() - 1)
			elif size.y < upper_limit: middle.append(variants.size() - 1)
			else: tall.append(variants.size() - 1)
		lightloom_entries.append({"bundle": bundle,
			"overview_crowns": OverviewCrowns.addresses(bundle,lightloom_entries.size(),preset.anchor)})
	variants.make_read_only()
	preset.variants = variants
	preset.distribution = _distribution(entries.map(func(entry): return entry.weight))
	preset.make_read_only()
	presets[key] = preset
	_tree_subset("yard:" + key, preset, entries, yards)
	_tree_subset("hill:" + key, preset, entries, hills)
	if key == "biome:tropical-subcanopy":
		_tree_subset("orchard:tree", preset, entries, harvest)
	if layered:
		_tree_subset(key + ":low", preset, entries, low, true)
		_tree_subset(key + ":mid", preset, entries, middle, true)
		_tree_subset(key + ":tall", preset, entries, tall, true)

# Only the selection weights change. Both views use the original native
# pixels, root and shadow caster with no extra material or draw.
func _tree_subset(key: String, source: Dictionary, entries: Array, indices: Array[int], cycle: bool = false) -> void:
	if indices.is_empty(): return
	if not cycle and indices.size() == entries.size():
		presets[key] = source
		return
	var subset = source.duplicate()
	var variants: Array[Dictionary] = []
	var weights = []
	for i in indices:
		variants.append(source.variants[i])
		weights.append(1.0 if cycle else entries[i].weight)
	if cycle:
		subset.variant_spacing = 1
		subset.variant_cycle = indices.size()
	variants.make_read_only()
	subset.variants = variants
	subset.distribution = _distribution(weights)
	subset.make_read_only()
	presets[key] = subset

func _install_details(path: String, family: String = "detail:") -> void:
	var definitions: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert(Vector2i(definitions.native_cell[0], definitions.native_cell[1]) == Vector2i.ONE * WorldTypes.CELL_PIXELS and not definitions.adaptive_resolution)
	var grouped = {}
	var weights = {}
	for entry: Dictionary in definitions.variants:
		var authored: bool = entry.lighting == "lightloom"
		var bundle: Dictionary = LightloomGeometry.from_sprite(entry.manifest, int(definitions.native_cell[0])) if authored else WoodlandPropGeometry.from_sprite(entry.manifest)
		var material: ShaderMaterial = bundle.material
		materials.append(material)
		var prop_variant = -1 if authored else prop_batch.register(bundle)
		var shadow_material: ShaderMaterial = bundle.crown_caster
		if authored:
			detail_lightloom_entries.append({"bundle":bundle})
		var parts = PackedInt32Array()
		for role in (["leaves", "shadow"] if authored else ["bark", "shadow"]):
			if role == "shadow" and not bundle.get("casts_shadow", true): continue
			var visible: bool = role in ["leaves", "bark"]
			parts.append(batches.size())
			batches.append({"mesh": bundle.visible if visible else bundle[role], "role": role,
				"material": material if visible else (shadow_material if shadow_material else named_materials.volume_shadow),
				"water_reflection":bundle.get("water_reflection",true) if visible else false,
				"shadow": GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if visible else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY})
			if not authored and visible: batches[-1].prop_variant = prop_variant
			if not visible and not shadow_material and not bundle.get("upright", false):
				_analytic_sources[batches.size() - 1] = {"variant": prop_variant, "lobes": bundle.lobes}
		var spawn = {"name": bundle.id, "art": bundle.id, "family": family + entry.kind,
			"scale": Vector2.ONE, "parts": parts, "contact": bundle.contact,
			"ambient": bundle.ambient, "neighbour": bundle.neighbour}
		spawn.make_read_only()
		if not grouped.has(entry.kind):
			grouped[entry.kind] = []
			weights[entry.kind] = []
		grouped[entry.kind].append(spawn)
		weights[entry.kind].append(entry.get("weight", 1.0))
	for kind: String in grouped:
		var variants: Array = grouped[kind]
		var distribution = _distribution(weights[kind])
		variants.make_read_only()
		# Batched prop vertices are baked in world units. Canopy receivers use native source coordinates.
		var is_canopy: bool = batches[variants[0].parts[0]].role == "leaves"
		var presentation_scale = LightloomGeometry.DISPLAY_SCALE if is_canopy else 1.0
		var preset = {"anchor": Vector2(4, 8), "halo": Vector2i(1, 2), "presentation_scale": Vector3.ONE * presentation_scale,
			"yaw_range": 0.0, "variants": variants, "distribution": distribution}
		# A rock ledge or fallen log has about six cells of clear space.
		# Spread silhouettes over that footprint, as for an open stand.
		if family == "detail:" and kind in ["chalk","basalt","sandstone","fallen-log"]:
			preset.variant_spacing = 6
		preset.make_read_only()
		presets[family + kind] = preset
		if family == "detail:": detail_kinds.append(kind)

static func _material(definition: Dictionary) -> ShaderMaterial:
	var material = ShaderMaterial.new()
	material.shader = load(definition.shader)
	for key in definition.textures:
		material.set_shader_parameter(key, load(definition.textures[key]))
	for key in definition.parameters:
		var value = definition.parameters[key]
		material.set_shader_parameter(key, Color.html(value) if value is String and value.begins_with("#") else value)
	return material
