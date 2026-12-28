class_name ShrubMeshBuilder
extends RefCounted

# Visible and shadow drawings share one rooted card, like trees.
# Native PNG variants share the same mesh, material and chunk batch.

static func make_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 1, 0), Vector3(0.5, 1, 0), Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

# Export-time only. Bundles contain the finished atlas alongside the shrub mesh.
static func build_atlas() -> Image:
	# Preserve the artist's native pixels. Only transparent margins are shifted
	# to centre each crown and put its lowest opaque row at the shared root.
	var art: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/bushes.json"))
	var size: int = art.size
	assert(not art.sprites.is_empty(), "Bush atlas requires native PNG sprites")
	var image = Image.create(size * art.sprites.size(), size, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	for index in range(art.sprites.size()):
		var texture: Texture2D = load(art.sprites[index])
		var source = texture.get_image()
		source.convert(Image.FORMAT_RGBA8)
		assert(source.get_size() == Vector2i(size, size), "Bush sprites must match the native canvas; no resampling")
		var bounds = source.get_used_rect()
		assert(bounds.has_area(), "Bush sprites must contain an opaque crown")
		var destination = Vector2i((size - bounds.size.x) / 2, size - bounds.size.y)
		image.blit_rect(source, bounds, Vector2i(index * size, 0) + destination)
	return image
