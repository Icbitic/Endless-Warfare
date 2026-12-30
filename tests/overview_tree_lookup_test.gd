extends SceneTree

var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_TREE_LOOKUP: "+message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	_check_large_palette()
	var library = MeshObjectLibrary.new()
	var artwork: Array[Image] = []
	var anchors: Array[Vector2i] = []
	for entry in library.lightloom_entries:
		var manifest: Dictionary = entry.bundle.manifest
		artwork.append(LightloomTreeGeometry.image(manifest.art))
		anchors.append(Vector2i(manifest.root[0],manifest.root[1]))
	var labels = OverviewTreeLookup.new(artwork)
	var mismatch = 0
	var expected_format := Image.FORMAT_R8 if labels.palette.size() <= 256 else Image.FORMAT_RG8
	var near = Rect2i(-16,-16,32,32)
	var far = Rect2i(near.position+Vector2i(640000000,-640000000),near.size)
	for index in range(artwork.size()):
		var art = artwork[index]
		var preset = {"distribution":PackedFloat32Array([1.0]),"variants":[{"art":"tree","scale":Vector2.ONE}],
			"anchor":Vector2(4,8),"presentation_scale":Vector3.ONE}
		var image = labels.build(near,{Vector2i.ZERO:true},preset,99,{"tree":index},anchors,func(): return false)
		var distant = labels.build(far,{far.get_center():true},preset,99,{"tree":index},anchors,func(): return false)
		check(image.get_data()==distant.get_data(),"signed distant roots preserve exact ink labels")
		check(image.get_format() == expected_format, "tree labels use the smallest lossless format")
		check(image.get_size()==near.size*8,"lookup uses the eight-pixel world grid")
		var top = -near.position*8+Vector2i(4,8)-anchors[index]
		for y in range(art.get_height()):
			for x in range(art.get_width()):
				var colour = image.get_pixelv(top+Vector2i(x,y))
				var label = roundi(colour.r*255) + 256*roundi(colour.g*255)
				var expected = art.get_pixel(x,y)
				mismatch += int(label != 0 if expected.a < 0.5 else label >= labels.palette.size() or labels.palette[label] != expected)
		# A tree clipped by the padded view edge still copies only its real ink.
		var clipped = labels.build(Rect2i(0,0,4,4),{Vector2i.ZERO:true},preset,99,{"tree":index},anchors,func(): return false)
		check(clipped.get_size()==Vector2i(32,32),"clipped stamp stays inside its destination")
	check(mismatch==0,"every original canopy and thin root pixel retains its exact ink")
	print("OVERVIEW_TREE_LOOKUP_RESULT: ","PASS" if failures==0 else "FAIL","; variants=",artwork.size()," mismatches=",mismatch)
	quit(int(failures>0))

func _check_large_palette() -> void:
	# The label after 255 must not wrap around to transparent ground.
	var art = Image.create(20,16,false,Image.FORMAT_RGBA8)
	for y in range(16):
		for x in range(20):
			art.set_pixel(x,y,Color8(x,y,192))
	var inks = OverviewTreeLookup.new([art])
	var family = {"distribution":PackedFloat32Array([1.0]),"variants":[{"art":"test","scale":Vector2.ONE}],
		"anchor":Vector2.ZERO,"presentation_scale":Vector3.ONE}
	var map = inks.build(Rect2i(0,0,4,4),{Vector2i.ZERO:true},family,1,{"test":0},[Vector2i.ZERO],func(): return false)
	check(map.get_format()==Image.FORMAT_RG8, "extended palette stores its high byte")
	for y in range(16):
		for x in range(20):
			var sample = map.get_pixel(x,y)
			var index = roundi(sample.r*255.0)+256*roundi(sample.g*255.0)
			check(inks.palette[index]==art.get_pixel(x,y),"extended palette is lossless")
