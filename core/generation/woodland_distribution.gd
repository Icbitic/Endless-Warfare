class_name WoodlandDistribution
extends RefCounted

# An island-wide intensity field followed by root competition makes stands
# without prescribing a centre, circular boundary or fixed number of trees.
# Large stands and smaller canopy gaps have independent, gently warped shapes.
var forest: FastNoiseLite
var _stands: FastNoiseLite
var _gaps: FastNoiseLite
var _warp_x: FastNoiseLite
var _warp_y: FastNoiseLite
var _warp_amplitude: float
var _regional = false
var _stand_gain = 1.0
var _rainforest = 0.0
var closed_canopy = 0.0
var root_spacing: float
var rainforest_edges = Vector4(-0.42, 0.08, 0.18, 0.42)

func _init(context: TerrainGenerationContext) -> void:
	var scale = float(context.profile.forest_scale)
	root_spacing = context.profile.tree_spacing
	forest = context.noise(41, scale, 3)
	_stands = context.noise(47, scale * 0.40, 2)
	var opening_scale = 0.55
	_warp_x = context.noise(59, scale * 0.8, 2)
	_warp_y = context.noise(61, scale * 0.8, 2)
	_warp_amplitude = scale * 0.16
	if not context.climate.is_empty():
		_regional = context.climate.region in [WorldClimate.Region.EQUATORIAL,WorldClimate.Region.SUBTROPICAL,WorldClimate.Region.COLD]
		_stand_gain = 2.4 if context.climate.region == WorldClimate.Region.EQUATORIAL else 1.3
		if context.climate.region == WorldClimate.Region.COLD:
			_stand_gain = lerpf(1.1,2.0,context.climate.forest)
		if context.climate.region in [WorldClimate.Region.EQUATORIAL,WorldClimate.Region.SUBTROPICAL]:
			_rainforest = smoothstep(0.52,0.74,context.climate.moisture)
			closed_canopy = _rainforest * context.profile.rainforest_density
			root_spacing = lerpf(root_spacing,maxf(1.0,root_spacing*0.8),_rainforest)
			root_spacing = maxf(1.0, root_spacing * lerpf(1.0, 0.38, closed_canopy))
			var margins = Vector4(-0.72, -0.13, 0.13, 0.32)
			_stand_gain = lerpf(_stand_gain,2.4,_rainforest)
			# Wet stands keep their close roots. Shorter, more frequent gaps
			# expose the staggered tree line without thinning every grove.
			opening_scale = lerpf(opening_scale, 0.36, closed_canopy)
			rainforest_edges = rainforest_edges.lerp(margins, closed_canopy)
	_gaps = context.noise(53, scale * opening_scale, 2)

func stand_parameters(context: TerrainGenerationContext) -> Dictionary:
	return {"size": context.size, "center": context.center, "clearing": context.clearing_radius,
		"land": context.land, "forest_scale": context.profile.forest_scale, "tree_density": context.profile.tree_density,
		"regional": _regional, "stand_gain": _stand_gain, "rainforest": _rainforest,
		"rainforest_edges": rainforest_edges, "closed_canopy": closed_canopy}

func noise_fields() -> Array:
	return [forest, _stands, _gaps, _warp_x, _warp_y]

func maximum_density() -> float:
	return 0.0015+_stand_gain if _regional else 1.0

func density(pos: Vector2, suitability: float) -> float:
	var displacement = Vector2(_warp_x.get_noise_2dv(pos), _warp_y.get_noise_2dv(pos)) * _warp_amplitude
	var sample_pos = pos + displacement
	var stand = forest.get_noise_2dv(sample_pos) * 0.72 + _stands.get_noise_2dv(sample_pos) * 0.28
	# Poor ground reduces the area of a stand as well as its seedling density.
	# Otherwise minimum root spacing can make marsh and dry forest equally full.
	var habitat = stand - maxf(0.0, 1.0 - suitability) * 0.22
	var gap = _gaps.get_noise_2dv(sample_pos)
	var edge = smoothstep(-0.18, 0.24, habitat)
	var opening = smoothstep(0.04, 0.30, gap)
	if _regional:
		# Wet tropical forest is the continuous matrix, with occasional canopy
		# gaps. Drier woodland retains separate stands and broad open ground.
		edge = lerpf(edge,smoothstep(rainforest_edges.x,rainforest_edges.y,habitat),_rainforest)
		opening = lerpf(opening,smoothstep(rainforest_edges.z,rainforest_edges.w,gap),_rainforest)
		return 0.0015+_stand_gain*pow(edge,lerpf(2.2,1.15,_rainforest))*(1.0-0.99*opening)
	# A sparse fringe admits occasional solitary trees into the meadow. Broad
	# smooth transitions keep the edge broken without salt-and-pepper planting.
	return 0.008 + 0.992 * pow(edge, 1.35) * (1.0 - 0.97 * opening)
