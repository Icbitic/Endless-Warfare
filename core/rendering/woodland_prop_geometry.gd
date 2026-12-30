class_name WoodlandPropGeometry
extends RefCounted

const SettlementArt = preload("res://core/world/settlement_art.gd")

# Span of the supporting frame, in native pixels. A standing sign only
# needs a thin board. A table or tripod keeps its depth under side light.
const FRAME_DEPTH = {"herbarium": 12.0, "survey-tripod": 8.0, "waystone": 6.0,
	"market-scales": 7.0, "sluice": 5.0, "cloth-awning": 12.0, "wrecked-beacon": 6.0,
	"grape-vine": 4.0, "sun-gate": 8.0, "torn-canopy": 10.0, "hoist": 7.0}

# Presentation behaviours are shared by a species across all of its paintings.
const MOTION = {
	"fern":5, "tropical-fern":5, "ginger":5, "hibiscus":5, "taro":5, "reeds":5, "wildflowers":5, "short-grass":5,
	"dune-grass":5, "sea-thrift":5,
	"aloe":5, "seed-heads":5, "dry-tussock":5, "dry-grass":5, "dry-sage":5, "strawflower":5,
	"cloudberry":5, "bearberry":5, "heath":5, "bilberry":5, "sea-purslane":5, "saxifrage":5, "cottongrass":5, "creeping-willow":5, "flowering-shrub":5, "seagrass":6, "rooted-seaweed":6,
	"lily-pad":7,
	"laundry":12, "dye-rail":12, "madder-rail":12, "net":12, "flag":12, "sails":12,
	"flag-cairn":13, "windsock":13,
}

# Flowers turn to seed heads in persistent snow. Fruit and cotton grass
# keep their colour even when the neighbour patch flowers.
const BLOSSOMS = ["saxifrage", "wildflowers", "heath", "strawflower",
	"sea-thrift", "flowering-shrub", "hibiscus", "ginger"]

# Shared with woodland_paint. Values above STANDING give an eave's
# first sheltered row, in the native coordinate system of the sprite.
enum Surface { SUBMERGED = -2, BLOSSOM, GROUND, STANDING }

static func _surface(manifest: Dictionary) -> int:
	var kind: String = manifest.kind
	if manifest.get("submerged", false): return Surface.SUBMERGED
	if kind in BLOSSOMS: return Surface.BLOSSOM
	if kind in SettlementArt.RAISED: return Surface.STANDING
	return SettlementArt.EAVES.get(kind, Surface.GROUND)

# Small non-foliage props need broad live lighting, rather than painted keys.
# The same native centres register the visible paint and its closed caster.
static func from_sprite(path: String) -> Dictionary:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var geometry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry))
	var art = LightloomTreeGeometry.image(manifest.art)
	var side = int(manifest.native_size[0])
	assert(side > 0 and side <= 3 * WorldTypes.CELL_PIXELS and art.get_size() == Vector2i(side, side))
	assert(Vector2i(manifest.logical_cell_size[0], manifest.logical_cell_size[1]) == Vector2i.ONE * WorldTypes.CELL_PIXELS)
	var units_per_pixel = 1.0 / WorldTypes.PIXELS_PER_UNIT
	assert(Vector2i(manifest.root[0], manifest.root[1]) == Vector2i(side / 2, side))
	assert(manifest.id == geometry.tree_id)
	# Exported texture resources can be remapped without the source PNG in PCK.
	if FileAccess.file_exists(manifest.art):
		assert(FileAccess.get_sha256(manifest.art) == geometry.source_sha256)
	NativePixelGeometry.register_coverage(art, geometry)
	var is_tree: bool = manifest.kind in ["broadleaf-seedling", "mangrove-seedling",
		"apple-tree", "pear-tree", "old-growth", "citrus", "broken-snag", "tree-fern", "creeping-willow"]
	var surface = Image.create(side, side, false, Image.FORMAT_RGBAF)
	for y in range(side):
		for x in range(side):
			var pixel = art.get_pixel(x, y)
			if pixel.a < 0.5: continue
			var index = y * side + x
			var normal: Array = geometry.normals[index]
			surface.set_pixel(x, y, Color(normal[0] * 0.5 + 0.5, normal[1] * 0.5 + 0.5,
				normal[2] * 0.5 + 0.5, geometry.receiver_heights[index] / 64.0))
	var visible = NativePixelGeometry.pixels(art, surface, Vector2(manifest.root[0], manifest.root[1]), 64.0, units_per_pixel)
	var centers = PackedVector4Array()
	var radii = PackedVector4Array()
	var contacts: Array = []
	for shape: Dictionary in geometry.primitives:
		var p = Vector3(shape.center[0], shape.center[1], shape.center[2]) * units_per_pixel
		var r = Vector3(shape.radii[0], shape.radii[1], shape.radii[2]) * units_per_pixel
		centers.append(Vector4(p.x, p.y, p.z, 0.0))
		radii.append(Vector4(r.x, r.y, r.z, 0.0))
		contacts.append(AABB(p - r, r * 2.0))
	var count = centers.size()
	centers.resize(8)
	radii.resize(8)
	var material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/woodland_prop.gdshader")
	material.set_shader_parameter("prop_art", ImageTexture.create_from_image(art))
	material.set_shader_parameter("prop_side", side)
	material.set_shader_parameter("prop_light_well", SettlementArt.LIGHT_WELLS.get(manifest.kind, Vector4.ZERO))
	material.set_shader_parameter("prop_pixel_size", units_per_pixel)
	material.set_shader_parameter("object_pixel_root", Vector2(side / 2, side))
	var bounds = art.get_used_rect()
	material.set_shader_parameter("prop_ink", Vector4(bounds.position.x,bounds.position.y,bounds.end.x,bounds.end.y))
	var motion: int = MOTION.get(manifest.kind, int(manifest.get("motion_mode", 0)))
	material.set_shader_parameter("prop_motion_mode", motion)
	material.set_shader_parameter("prop_surface", _surface(manifest))
	var ground = LightloomTreeGeometry.image(manifest.geometry.get_base_dir().path_join("ground-ambient.png"))
	ground.convert(Image.FORMAT_L8)
	var ambient = {"rect": Rect2i(Vector2i(-8, -8), ground.get_size()), "values": ground.get_data()}
	ambient.make_read_only()
	if is_tree: contacts = LightloomTreeGeometry.SpriteShadow.feet(art, manifest.root[0], units_per_pixel)
	var contact = ContactOcclusion.compile(contacts)
	var lobes := {"centers": centers, "radii": radii, "count": count}
	var neighbour = CanopyNeighbours.compile(lobes, 0.0)
	if not manifest.get("contact_shadow", true):
		contact = {"rect":Rect2i(),"values":PackedByteArray()}
		ambient = {"rect":Rect2i(),"values":PackedByteArray()}
		neighbour = {"bounds":AABB(),"ellipsoids":[]}
	var upright: bool = geometry.get("upright", false)
	var shadow: ArrayMesh
	if is_tree:
		shadow = LightloomTreeGeometry.SpriteShadow.build(art, manifest.root[0], float(geometry.receiver_heights.max()), units_per_pixel)
	elif upright:
		shadow = _panel(art,units_per_pixel,FRAME_DEPTH.get(manifest.kind,2.0))
	else:
		shadow = EllipsoidShadowGeometry.volumes(geometry.primitives, art, _opaque_runs(art), units_per_pixel)
	# The complete shadow now also spans the gaps between lobes. Start
	# external lighting rays outside that whole shape to avoid self-shadow.
	if upright or is_tree or count > 1:
		centers = centers.duplicate()
		radii = radii.duplicate()
		var box = shadow.get_aabb()
		var mid = box.get_center()
		var r = box.size * (sqrt(3.0) * .5)
		centers[0] = Vector4(mid.x, mid.y, mid.z, 0.0)
		radii[0] = Vector4(r.x, r.y, r.z, 0.0)
		count = 1
	material.set_shader_parameter("object_lobes", centers)
	material.set_shader_parameter("object_lobe_radii", radii)
	material.set_shader_parameter("object_lobe_count", count)
	var caster: ShaderMaterial
	if is_tree:
		caster = ShaderMaterial.new()
		caster.shader = preload("res://core/rendering/tree_canopy_shadow.gdshader")
	return {"id": manifest.id, "visible": visible, "material": material,
		"shadow": shadow, "crown_caster": caster, "upright": upright, "lobes": lobes,
		"contact": contact, "ambient": ambient,"neighbour":neighbour,
		"casts_shadow":bool(manifest.get("casts_shadow", true)),
		# A floating pad lies on the mirror plane. Upright reeds and stones rise above it.
		"water_reflection":manifest.kind != "lily-pad" and not manifest.get("submerged", false)}

# Bake the holes in rails, hanging cloth and the forks of signs into
# the same static caster batch. Join identical rows into one box.
static func _opaque_runs(art: Image) -> Array[Rect2i]:
	var boxes: Array[Rect2i] = []
	var tails = {}
	var size = art.get_size()
	for y in size.y:
		var x = 0
		while x < size.x:
			if art.get_pixel(x, y).a < .5:
				x += 1
				continue
			var start = x
			while x < size.x and art.get_pixel(x, y).a >= .5: x += 1
			var run = Vector2i(start, x)
			var last: int = tails.get(run, -1)
			if last >= 0 and boxes[last].end.y == y:
				boxes[last].size.y += 1
			else:
				tails[run] = boxes.size()
				boxes.append(Rect2i(start, y, x - start, 1))
	return boxes

static func _panel(art: Image, unit: float, depth: float) -> ArrayMesh:
	var boxes := _opaque_runs(art)
	var size := art.get_size()
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var indices = PackedInt32Array()
	var cube = BoxMesh.new()
	var rise = FoliageChunkBuilder.HEIGHT_SCALE
	for box in boxes:
		var center = Rect2(box).get_center()
		var at = Vector3(center.x - size.x * .5, (size.y - center.y) * rise, 0.0)
		# The feet and thin crossbars should not fill the whole frame.
		var thickness = clampf(box.size.x * 0.5, 2.0, depth)
		var scale = Vector3(box.size.x, box.size.y * rise, thickness)
		NativePixelGeometry.append_volume(vertices, normals, indices, cube, Transform3D(Basis.from_scale(scale * unit), at * unit))
	return NativePixelGeometry.volume_mesh(vertices, normals, indices)
