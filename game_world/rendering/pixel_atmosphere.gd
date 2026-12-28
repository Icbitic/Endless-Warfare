class_name PixelAtmosphere
extends RefCounted

# The ordinary world remains the colour baseline. This optional low air layer
# uses Forward+'s shadowed volumetric scattering at the native render grid.
# No artwork, simulation cells, or Lightloom pre-shadow colours are rewritten.
var environment: Environment
var sun: DirectionalLight3D
var volume: FogVolume
var material: ShaderMaterial
var enabled = false
var strength = 0.65
var supported = false
var _scene: Node3D
var _parameters: Dictionary = {}

func configure(scene: Node3D, settings: Environment, light: DirectionalLight3D) -> void:
	environment = settings
	sun = light
	supported = RenderingServer.get_current_rendering_method() == "forward_plus"
	if not supported: return
	_scene = scene
	environment.volumetric_fog_density = 0.0
	environment.volumetric_fog_albedo = Color.WHITE
	environment.volumetric_fog_emission = Color.BLACK
	environment.volumetric_fog_ambient_inject = 0.0
	environment.volumetric_fog_gi_inject = 0.0
	environment.volumetric_fog_sky_affect = 1.0
	environment.volumetric_fog_anisotropy = 0.22
	environment.volumetric_fog_detail_spread = 0.5
	# Native pixels and fixed clocks must remain stable; TAA-style trails would
	# make the painted tree boundaries crawl while the sun or clouds move.
	environment.volumetric_fog_temporal_reprojection_enabled = false
	_update()

func _create_volume() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/pixel_atmosphere.gdshader")
	volume = FogVolume.new()
	volume.name = "LowAirScattering"
	volume.shape = RenderingServer.FOG_VOLUME_SHAPE_WORLD
	volume.material = material
	_scene.add_child(volume)
	for key in _parameters:
		material.set_shader_parameter(key, _parameters[key])

func set_parameter(key: String, value: Variant) -> void:
	if key == "volumetric_lighting":
		enabled = value
	elif key == "atmosphere_strength":
		strength = clampf(float(value), 0.0, 1.5)
	if key in ["animation_time", "environmental_animation", "cloud_direction", "cloud_speed"]:
		_parameters[key] = value
		if material: material.set_shader_parameter(key, value)
	_update()

func _update() -> void:
	if not supported: return
	environment.volumetric_fog_enabled = enabled and strength > 0.0
	if not environment.volumetric_fog_enabled:
		if volume: volume.visible = false
		return
	if not volume: _create_volume()
	volume.visible = true
	material.set_shader_parameter("atmosphere_strength", strength)
	# FogVolume density is quantized internally in steps of 1/1024. Keep the
	# thin air layer representable and control brightness through the light,
	# rather than silently dropping a very low local density to zero.
	sun.light_volumetric_fog_energy = strength * 3.0

func sync(camera: Camera3D, origin: Vector2) -> void:
	if not supported or not enabled: return
	environment.volumetric_fog_length = camera.far
	material.set_shader_parameter("presentation_origin", origin.posmod(65536.0))

func report() -> Dictionary:
	return {"supported":supported,"enabled":supported and enabled and strength > 0.0,
		"strength":strength,"native_grid":true,"temporal_reprojection":false,
		"geometry_shadows":true}
