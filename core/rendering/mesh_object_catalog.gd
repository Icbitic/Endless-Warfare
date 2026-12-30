class_name MeshObjectCatalog
extends Resource

# Imported batched meshes used by world workers.
const VERSION = 10
@export var format_version: int = VERSION
@export var source_fingerprint: String
@export var data: Dictionary
