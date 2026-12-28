class_name GrassMeshBuilder
extends RefCounted

# Use the demo's authored billboard quad. Alpha masks supply the blade clusters,
# so each tuft needs two triangles rather than a mesh for every blade.
static func make_mesh() -> ArrayMesh:
	var source: Node3D = load("res://asset/vegetation/pixelage/grass_plane.glb").instantiate()
	var node: MeshInstance3D = source.get_child(0)
	var transform = node.transform
	transform.basis = transform.basis.scaled(Vector3.ONE * 2.0)
	var mesh = NativePixelGeometry.transformed_mesh(node.mesh, transform)
	source.free()
	return mesh
