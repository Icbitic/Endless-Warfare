class_name WorldPresentationState
extends RefCounted

# Typed logical inputs. Shader bindings and camera-relative transforms belong
# to presentation passes; changing one never mutates simulation or asset data.
var revision: int = 0
var geographic_climate: bool = false
var climate_auto_weather: bool = true
var climate_sea_ice: float = 0.0
var climate_snow_drift: float = 0.0
var world_solar_days: float = 0.5
var climate_seed: float = 0.0
var _assigned: Dictionary[StringName, bool] = {}
var _types: Dictionary[StringName, int] = {}
var ambient_occlusion: bool = false
var animation_time: float = 0.0
var atmosphere_strength: float = 0.0
var canopy_ambient_strength: float = 0.0
var canopy_local_shadows: bool = false
var cloud_active_instance_filter: bool = false
var cloud_altitude: float = 0.0
var cloud_cached_deformation: bool = false
var cloud_cover_reserve: float = 0.0
var cloud_cover_softness: float = 0.0
var cloud_coverage: float = 0.0
var cloud_direction: Vector2 = Vector2.ZERO
var cloud_scale: float = 0.0
var cloud_shadows: bool = false
var cloud_spacing: int = 0
var cloud_speed: float = 0.0
var cloud_sun_slope: Vector2 = Vector2.ZERO
var cloud_trim_pool: bool = false
var directional_shadows_enabled: bool = false
var environment_debug: int = 0
var environmental_animation: bool = false
var foliage_lighting: bool = false
var interactor_count: int = 0
var interactors: Array[Vector4] = []
var island_ground_enabled: bool = false
var lightloom_cached_receiving: bool = false
var lightloom_shadow_debug: int = 0
var lightloom_temporal_budget: bool = false
var map_origin: Vector2 = Vector2.ZERO
var meadow_enabled: bool = false
var meadow_plain: bool = false
var meadow_seed: float = 0.0
var mud_detail_enabled: bool = false
var mud_seed: float = 0.0
var mud_sun_slope: Vector2 = Vector2.ZERO
var object_sun: Vector3 = Vector3.ZERO
var presentation_origin: Vector2 = Vector2.ZERO
var prop_motion_enabled: bool = true
var prop_motion_time: float = -1.0
var volumetric_lighting: bool = false
var water_bed_debug: bool = false
var water_coast_debug: bool = false
var water_cell_pixels: float = 8.0
var water_detail: float = 1.0
var water_coverage_debug: bool = false
var water_effects: bool = false
var water_fast_paths: bool = false
var water_reflections: bool = false
var water_seed: float = 0.0
var water_wave_debug: bool = false
var weather_light: Vector3 = Vector3.ZERO
var weather_rain: float = 0.0
var weather_snow: float = 0.0
var weather_snow_cover: float = 0.0
var weather_ice: float = 0.0
var wind_strength: float = 0.0
var world_season: Vector4 = Vector4.ZERO
var world_twilight: Vector4 = Vector4.ZERO
var world_ambient_tint: Vector4 = Vector4(1.0, 1.0, 1.0, 0.0)
var world_ambient_strength: float = 0.0
var world_daylight_gain: float = 0.0

func _init() -> void:
	# Compile reflection metadata once, not once per weather/light update.
	for field in get_property_list():
		if field.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and not field.name.begins_with("_") and field.name != &"revision":
			_types[field.name] = field.type

func accepts_value(key: StringName, value: Variant) -> bool:
	var expected: int = _types.get(key,-1)
	if expected == TYPE_FLOAT and typeof(value) == TYPE_INT: return true
	if expected != typeof(value): return false
	if key == &"interactors": return value.all(func(item): return item is Vector4)
	return true

func assign_value(key: StringName, value: Variant) -> bool:
	if not accepts_value(key,value):
		push_error("Unknown or invalid presentation field: %s" % key)
		return false
	if typeof(get(key)) == TYPE_FLOAT: value = float(value)
	if key == &"interactors":
		var typed: Array[Vector4] = []
		typed.assign(value)
		set(key,typed)
	else: set(key,value)
	_assigned[key] = true
	revision += 1
	return true

func has_value(key: StringName) -> bool:
	return _assigned.has(key)
