extends RefCounted

# Cosmetic weather shares the existing sun, wind and native pixel viewport.
# Presets never replace the solar direction/colour, artwork or simulation data.
const Precipitation = preload("res://game_world/rendering/pixel_precipitation.gd")
const PRESETS = {
	"clear": {"sun":1.0, "ambient":1.0, "wind":1.0, "cloud":0.0, "softness":0.0, "rain":0.0, "snow":0.0, "snow_cover":0.0, "ice":0.0, "fog":0.0, "tint":Color.WHITE},
	"cloudy": {"sun":0.74, "ambient":1.18, "wind":1.1, "cloud":0.28, "softness":0.12, "rain":0.0, "snow":0.0, "snow_cover":0.0, "ice":0.0, "fog":0.0, "tint":Color(0.97,0.985,1.0)},
	"light_rain": {"sun":0.62, "ambient":1.16, "wind":1.4, "cloud":0.43, "softness":0.12, "rain":0.38, "snow":0.0, "snow_cover":0.0, "ice":0.0, "fog":0.0, "tint":Color(0.94,0.97,1.0)},
	"rain": {"sun":0.56, "ambient":1.18, "wind":1.4, "cloud":0.50, "softness":0.14, "rain":0.80, "snow":0.0, "snow_cover":0.0, "ice":0.0, "fog":0.0, "tint":Color(0.94,0.97,1.0)},
	"snowy": {"sun":0.72, "ambient":1.20, "wind":0.75, "cloud":0.32, "softness":0.12, "rain":0.0, "snow":0.68, "snow_cover":0.62, "ice":0.72, "fog":0.0, "tint":Color(0.96,0.985,1.0)},
	"foggy": {"sun":0.83, "ambient":1.1, "wind":0.3, "cloud":0.12, "softness":0.1, "rain":0.0, "snow":0.0, "snow_cover":0.0, "ice":0.0, "fog":0.72, "tint":Color(0.985,0.995,1.0)}
}
var mode = "clear"
var values: Dictionary = PRESETS.clear.duplicate()
var _from: Dictionary = values.duplicate()
var _target: Dictionary = values.duplicate()
var duration = 0.0
var elapsed = 0.0
var revision = 0
var _applied = -1
var _renderer: WorldRenderer
var rain: Node3D
var snow: Node3D
var haze: ColorRect
var _haze_layer: CanvasLayer
var _haze_material: ShaderMaterial
var _time = -1.0
var _animated = true
var _last_canvas = Transform2D()
var _last_size = Vector2.ZERO
var _last_origin = Vector2i(2147483647,2147483647)
var _last_light = Vector3(-1,-1,-1)
var _trim_pending = false
var _weather_view = Rect2()
var _mist_in_range = true
var _sky = Vector4(1.0,1.0,1.0,0.0)
var _twilight = Vector4.ZERO
var _air_revision = -1
var _air_bounds = Rect2i()
var _air_texture: ImageTexture

func configure(renderer: WorldRenderer) -> void:
	_renderer = renderer
	rain = Precipitation.new()
	rain.name = "NativePixelRain"
	renderer.attach_weather_effect(rain)
	snow = Precipitation.new(true)
	snow.name = "NativePixelSnow"
	renderer.attach_weather_effect(snow)
	_haze_layer = CanvasLayer.new()
	_haze_layer.name = "PixelWeatherHaze"
	_haze_layer.layer = 1
	renderer.add_child(_haze_layer)
	haze = ColorRect.new()
	haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_haze_material = ShaderMaterial.new()
	_haze_material.shader = preload("res://core/rendering/pixel_weather_haze.gdshader")
	_haze_material.set_shader_parameter("art_pixels_per_unit", WorldTypes.PIXELS_PER_UNIT)
	haze.material = _haze_material
	_haze_layer.add_child(haze)
	set_parameter("animation_time",_time)
	set_parameter("environmental_animation",_animated)
	set_parameter("cloud_direction",renderer.cloud_direction)
	apply()

func target_values() -> Dictionary:
	return _target.duplicate()

func select(preset: String, seconds: float = 5.0, amount: float = 1.0) -> void:
	var chosen = preset if PRESETS.has(preset) else "clear"
	var target = {}
	for key in values:
		target[key] = PRESETS[chosen][key] if amount >= 1.0 else (PRESETS.clear[key] if amount <= 0.0 else lerp(PRESETS.clear[key], PRESETS[chosen][key],amount))
	blend_to(chosen,target,seconds)

func blend_to(preset: String, target: Dictionary, seconds: float) -> void:
	assert(PRESETS.has(preset) and target.size() == PRESETS.clear.size())
	mode = preset
	_from = values.duplicate()
	_target = target.duplicate()
	duration = maxf(seconds,0.0)
	elapsed = 0.0
	_trim_pending = true
	if _renderer:
		# One capacity increase before blending, never a rebuild every frame.
		_renderer.set_presentation_parameter("cloud_cover_reserve", minf(1.0,_renderer.cloud_coverage + maxf(values.cloud + values.softness * 0.5,_target.cloud + _target.softness * 0.5)))
	if duration == 0.0:
		values = _target.duplicate()
		revision += 1
		apply()

func advance(delta: float) -> void:
	if elapsed >= duration: return
	elapsed = minf(elapsed + maxf(delta,0.0),duration)
	var t = smoothstep(0.0,1.0,elapsed / duration)
	if elapsed >= duration: values = _target.duplicate()
	else:
		for key in values: values[key] = lerp(_from[key],_target[key],t)
	revision += 1

func update(delta: float) -> void:
	advance(delta)
	apply()

# Direct light comes from the shared sky clock. A moving weather front changes
# the diffuse hemisphere independently, including between named presets.
func set_sky(sky: Vector4, twilight: Vector4) -> void:
	_sky = sky
	_twilight = twilight
	# Climate can be sampled before the viewport is attached. configure()
	# applies the most recent sky when the material instances become ready.
	if _renderer: _apply_sky()

func _apply_sky() -> void:
	var rain_mass = float(values.rain)
	var mist = float(values.fog)
	var snow_bank = maxf(float(values.snow), float(values.snow_cover) * 0.78)
	var deck = maxf(mist, float(values.cloud) * 1.45)
	var sky = _sky
	# A silver sky over cast shadows, a cooler blue in rain and soft bounced
	# light off snow. Sunlit slopes retain some warmth right through sunset.
	sky += Vector4(-0.10, 0.03, 0.20, 0.08) * deck
	sky += Vector4(-0.12, 0.06, 0.15, 0.02) * rain_mass
	sky += Vector4(0.08, 0.045, -0.07, 0.10) * mist
	var low = clampf((_sky.z - 1.0) * 0.76, 0.0, 1.0)
	sky += Vector4(0.11, 0.21, 0.03, 0.04) * snow_bank
	sky = sky.lerp(Vector4(1.02, 1.53, 1.79, 0.28), low * snow_bank * 0.98)
	var glow = _twilight
	var scatter = (1.0 - 0.66 * deck) * (1.0 - 0.67 * snow_bank)
	glow.x *= scatter
	glow.y *= scatter
	glow.z *= scatter
	if sky != _renderer.presentation.world_ambient_tint:
		_renderer.set_presentation_parameter("world_ambient_tint", sky)
	if rain and glow.w != _renderer.presentation.world_twilight.w:
		rain.material.set_shader_parameter("after_dark", glow.w)
		snow.material.set_shader_parameter("after_dark", glow.w)
	if glow != _renderer.presentation.world_twilight:
		_renderer.set_presentation_parameter("world_twilight", glow)

func apply() -> void:
	if not _renderer or not rain: return
	if _applied == revision: return
	_applied = revision
	_apply_sky()
	_renderer.apply_sun_radiance()
	_renderer.set_presentation_parameter("world_ambient_strength",_renderer.ambient_fill * float(values.ambient))
	_renderer.set_presentation_parameter("wind_strength",_renderer.wind_strength * float(values.wind))
	_renderer.set_presentation_parameter("cloud_cover_softness",values.softness)
	_renderer.set_presentation_parameter("cloud_coverage",clampf(_renderer.cloud_coverage + float(values.cloud),0.0,1.0))
	_renderer.set_presentation_parameter("weather_rain",values.rain)
	_renderer.set_presentation_parameter("weather_snow",values.snow)
	_renderer.set_presentation_parameter("weather_snow_cover",values.snow_cover)
	_renderer.set_presentation_parameter("weather_ice",values.ice)
	rain.set_amount(values.rain)
	snow.set_amount(values.snow)
	for precipitation in [rain,snow]:
		precipitation.material.set_shader_parameter("wind_strength",_renderer.wind_strength * float(values.wind))
	haze.visible = float(values.fog) > 0.00001
	_haze_material.set_shader_parameter("haze_amount",values.fog)
	if _trim_pending and elapsed >= duration:
		_trim_pending = false
		_renderer.set_presentation_parameter("cloud_trim_pool",true)

func invalidate() -> void:
	_applied = -1
	apply()

func update_sun() -> void:
	if not rain: return
	# Keep rain legible against shaded trees and the sky reflected in a pool.
	# Mix at the horizon while solar radiance is zero, independent of azimuth.
	var solar = clampf(_renderer.sun_energy,0.0,1.0)
	var daylight = 1.0 - _twilight.w if _renderer.presentation.geographic_climate else solar
	var warm = (1.0 - smoothstep(0.0, 0.82, daylight)) * clampf(_twilight.x,0.0,1.0)
	var direct = Color.WHITE.lerp(_renderer.sun_color,solar)
	var tint = Color("7598b6").lerp(Color("d4e2e2").lerp(direct,0.23), daylight)
	tint = tint.lerp(Color("f2bf94"),warm * 0.44)
	rain.material.set_shader_parameter("precipitation_colour",tint)
	var snow_tint = Color("c2ddfa").lerp(Color("f9fcff").lerp(direct,0.12),daylight)
	snow.material.set_shader_parameter("precipitation_colour",snow_tint)
	var air = Color("506486").lerp(Color("cbd7d0").lerp(direct,0.28),daylight)
	_haze_material.set_shader_parameter("haze_colour",air.lerp(Color("fccfaf"), warm * 0.52))
	var mirror = Color("4e739a").lerp(Color("bcd4db").lerp(direct,0.30),daylight)
	mirror = mirror.lerp(Color("f29b76"),warm * 0.59)
	var light = Vector3(mirror.r,mirror.g,mirror.b)
	if light != _last_light:
		_last_light = light
		_renderer.set_presentation_parameter("weather_light",light)

func set_parameter(key: String, value: Variant) -> void:
	if key == "animation_time": _time = value
	elif key == "environmental_animation": _animated = value
	if rain and key in ["animation_time","environmental_animation","cloud_direction"]:
		for precipitation in [rain,snow]:
			precipitation.material.set_shader_parameter(key,value)
	if _haze_material and key in ["animation_time","environmental_animation","cloud_direction"]:
		_haze_material.set_shader_parameter(key,value)

func sync_view() -> void:
	if not rain: return
	var transform = _renderer.get_global_transform_with_canvas()
	var size = _renderer.get_viewport_rect().size
	var origin: Vector2i = _renderer.cell_origin
	if transform != _last_canvas or size != _last_size or origin != _last_origin:
		_last_canvas = transform
		_last_size = size
		_last_origin = origin
		haze.size = size
		var inverse = transform.affine_inverse()
		var start = inverse * Vector2.ZERO
		# Use the visible span, never the padded render allocation that jumps
		# between raster sizes when zooming. Keep the world phase in integers.
		_weather_view = Rect2(start, inverse.basis_xform(size))
		var phase = Vector2(origin % 8192) * WorldTypes.CELL_SIZE
		_haze_material.set_shader_parameter("native_origin",(start + phase).posmod(65536.0))
		_haze_material.set_shader_parameter("native_size",_weather_view.size)
		var visibility = 1.0 - smoothstep(1500.0, 3400.0, maxf(_weather_view.size.x, _weather_view.size.y))
		_haze_material.set_shader_parameter("distance_fade",visibility)
		_mist_in_range = visibility > 0.0
	_haze_layer.visible = _mist_in_range and _renderer.is_visible_in_tree()
	var falling = rain.is_active() or snow.is_active()
	if not falling and not _renderer.cloud_shadows: return
	var view = _renderer.native_view()
	if falling:
		rain.sync(_weather_view,view.cell_origin,view.pixel_offset,view.visible)
		snow.sync(_weather_view,view.cell_origin,view.pixel_offset,view.visible)
	_sync_shelter(view)

# Only upload when a chunk enters, leaves or changes. Cloud shadows,
# rain and snow share one cutaway mask with one RG8 texel per cell.
func _sync_shelter(view: NativeViewState) -> void:
	var side = WorldTypes.CHUNK_SIZE
	var bounds = Rect2i()
	if not view.weather_masks.is_empty() and view.visible:
		bounds = WorldTypes.chunk_footprint(_renderer.visible_cell_rect().grow(2))
		var offset = Vector2(view.cell_origin - bounds.position * side) + view.bounds.position / WorldTypes.CELL_SIZE
		view.composite.set_shader_parameter("shelter_offset", offset)
	if bounds == _air_bounds and view.weather_revision == _air_revision: return
	_air_bounds = bounds
	_air_revision = view.weather_revision
	var image: Image
	for chunk in view.weather_masks:
		if not bounds.has_point(chunk): continue
		if not image:
			image = Image.create(bounds.size.x * side, bounds.size.y * side, false, Image.FORMAT_RG8)
			image.fill(Color.BLACK)
		image.blit_rect(view.weather_masks[chunk], Rect2i(0,0,side,side), (chunk - bounds.position) * side)
	if image:
		if _air_texture and Vector2i(_air_texture.get_size()) == image.get_size(): _air_texture.update(image)
		else: _air_texture = ImageTexture.create_from_image(image)
	for material in [rain.material, snow.material, view.composite]:
		material.set_shader_parameter("shelter_active", image != null)
		if image:
			material.set_shader_parameter("shelter_map", _air_texture)
			if material != view.composite: material.set_shader_parameter("shelter_origin", bounds.position * side)

func report() -> Dictionary:
	return {"preset":mode,"transitioning":elapsed < duration,"transition_progress":1.0 if duration <= 0.0 else elapsed / duration,
		"values":values,"volumetric_weather":false,"pixel_basis":1.0 / WorldTypes.PIXELS_PER_UNIT,"cell_pixels":WorldTypes.CELL_PIXELS,
		"rain_instances":rain.instance_count() if rain else 0,"snow_instances":snow.instance_count() if snow else 0,"haze_native_pixels":true}
