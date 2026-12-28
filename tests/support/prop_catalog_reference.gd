extends RefCounted

# The authored catalogues declare which variants the runtime bake must pack.
# Count them independently of the baked library rather than freezing an old
# total that silently excludes later regional artwork.
static func simple_count() -> int:
	var count = 0
	for path in ["res://asset/vegetation/woodland-details/details.json",
		"res://asset/vegetation/island-details/details.json",
		"res://asset/vegetation/biome-details/details.json",
		"res://asset/structures/settlements/details.json"]:
		var catalogue: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		for entry: Dictionary in catalogue.variants:
			count += int(entry.lighting == "simple")
	return count
