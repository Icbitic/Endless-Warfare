extends RefCounted

# One continuous drawing per tree. Every crown uses the same mesh for the
# land and its reflection, with the original texels defining the silhouette.
const STRIDE = FoliageChunkBuilder.INSTANCE_FLOATS
const Program = preload("res://core/rendering/lightloom_tree_strips.gdshader")

var mesh: ArrayMesh
var reach := Vector2.ZERO
var paint: ImageTexture
var normals: ImageTexture
var rows: ImageTexture
var receivers: ImageTexture
var centroids: ImageTexture

func configure(variants: Array, layout: Dictionary, surfaces: ImageTexture, slots: ImageTexture) -> void:
	Program.get_rid()
	receivers = surfaces
	centroids = slots
	reach = Vector2.ZERO
	var pigments = Image.create(layout.size.x, layout.size.y, false, Image.FORMAT_RGBA8)
	var fitted = Image.create(layout.size.x, layout.size.y, false, Image.FORMAT_RGBAF)
	var table = Image.create(3, variants.size(), false, Image.FORMAT_RGBAF)
	for slot in variants.size():
		var bundle: Dictionary = variants[slot].bundle
		var region = Rect2i(Vector2i.ZERO, bundle.native_size)
		var origin: Vector2i = layout.origins[slot]
		var material: ShaderMaterial = bundle.material
		var art: Image = material.get_shader_parameter("tree_art").get_image()
		var ink := art.get_used_rect()
		pigments.blit_rect(art, region, origin)
		fitted.blit_rect(bundle.reflection_normals.get_image(), region, origin)
		var root: Vector2 = material.get_shader_parameter("object_pixel_root")
		var extent = root.max(Vector2(bundle.native_size) - root)
		reach = reach.max(extent * LightloomTreeGeometry.DISPLAY_SCALE)
		table.set_pixel(0, slot, Color(origin.x, origin.y, region.size.x, region.size.y))
		table.set_pixel(1, slot, Color(root.x, root.y, float(material.get_shader_parameter("tree_daylight_pigment")), 0.0))
		table.set_pixel(2, slot, Color(ink.position.x, ink.position.y, ink.end.x, ink.end.y))
	mesh = _mesh()
	paint = ImageTexture.create_from_image(pigments)
	normals = ImageTexture.create_from_image(fitted)
	rows = ImageTexture.create_from_image(table)

static func _mesh() -> ArrayMesh:
	var points = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3(1, 1, 0), Vector3.UP])
	var indices = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	var result = ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result

func make_material() -> ShaderMaterial:
	var result = ShaderMaterial.new()
	result.shader = Program
	result.set_shader_parameter("tree_art", paint)
	result.set_shader_parameter("paint_normals", normals)
	result.set_shader_parameter("paint_rows", rows)
	result.set_shader_parameter("lightloom_receiver_field", receivers)
	result.set_shader_parameter("lightloom_shadow_centroids", centroids)
	return result

# Keep the live renderer's neighbour addresses intact for uncached runs.
# Only the copies used with the computed visibility field need a paint ID.
static func append(target: PackedFloat32Array, source: PackedFloat32Array, variant: int) -> void:
	var start = target.size()
	target.append_array(source)
	for i in range(start + 14, target.size(), STRIDE): target[i] = variant
