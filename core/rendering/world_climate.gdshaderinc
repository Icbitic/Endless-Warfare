// Strategic-scale counterpart of WorldGeography / WorldClimate. Native views
// use the same model on the CPU; a continental viewport needs local sunlight
// at each longitude, rather than illuminating the entire band from its centre.
uniform float world_solar_days = 0.5;
uniform float climate_seed = 0.0;
uniform bool climate_auto_weather = true;
uniform vec2 geography_origin = vec2(0.0);
uniform vec2 geography_size = vec2(1.0);
uniform bool regional_chart = false;
uniform bool wrapped_band = false;
uniform bool ocean_basins = false;
uniform sampler2D map_contours : filter_linear, repeat_disable;
uniform sampler2D other_contours : filter_linear, repeat_disable;
uniform vec4 other_chart = vec4(0.0,0.0,1.0,1.0);
uniform float shore_mix = 0.0;
uniform sampler2D world_basin : filter_linear, repeat_enable;
const float WORLD_CIRCUMFERENCE = 786432.0;
const float WORLD_HALF_HEIGHT = 98304.0;

float annual_moisture(float lat,float lon,float phase) {
	return clamp(0.61+cos(lat*PI/30.0)*0.19+sin(lon*5.0+phase+lat*0.04)*0.16,0.12,0.98);
}

vec3 summer_meadow(float lat,float moisture) {
	float latitude = abs(lat);
	float dry = (1.0-smoothstep(0.43,0.62,moisture))*smoothstep(9.0,19.0,latitude);
	vec3 warm = mix(vec3(132.0,178.0,114.0),vec3(200.0,179.0,109.0),dry)/255.0;
	vec3 meadow = mix(warm,MEADOW_DAY,smoothstep(30.0,38.0,latitude));
	meadow = mix(meadow,vec3(135.0,168.0,121.0)/255.0,smoothstep(52.0,62.0,latitude));
	return mix(meadow,vec3(162.0,172.0,135.0)/255.0,smoothstep(66.0,77.0,latitude));
}

vec3 regional_meadow(vec2 cell) {
	float lat = clamp(-cell.y/WORLD_HALF_HEIGHT*90.0,-90.0,90.0);
	float lon = cell.x/WORLD_CIRCUMFERENCE*TAU;
	float phase = mod(climate_seed,997.0)/997.0*TAU;
	return summer_meadow(lat,annual_moisture(lat,lon,phase));
}

// The outer rails stay fixed in latitude. The major and minor ticks follow
// longitude as the viewer drags the band around its circumference.
vec3 chart_margin(vec2 cell) {
	float distance_px = (abs(cell.y)-WORLD_HALF_HEIGHT)*cell_pixels;
	float degrees = cell.x*(360.0/WORLD_CIRCUMFERENCE);
	float per_degree = WORLD_CIRCUMFERENCE*cell_pixels/360.0;
	float major = abs(mod(degrees+15.0,30.0)-15.0)*per_degree;
	float minor = abs(mod(degrees+2.5,5.0)-2.5)*per_degree;
	vec3 ink = mix(vec3(0.054,0.100,0.137),vec3(0.106,0.192,0.221),exp(-distance_px*0.022));
	float rule = 1.0-smoothstep(0.5,1.4,abs(distance_px-3.0));
	float tick = max((1.0-smoothstep(0.3,1.1,minor))*step(distance_px,7.0)*0.54,
		(1.0-smoothstep(0.5,1.3,major))*step(distance_px,13.0));
	return mix(ink,vec3(0.80,0.77,0.56),max(0.48*rule,step(3.0,distance_px)*tick));
}

// A light copper-green wash over cream chart stock. Soundings and the
// narrow depth contours are tied to the sea floor, including at the date line.
vec3 chart_sea(vec2 globe, float metres, float lat) {
	float level = sqrt(max(metres,0.0)/2100.0);
	float contour = level*5.0;
	float delta = fwidth(contour);
	float line = 1.0-smoothstep(0.0,max(0.003,delta*1.0),abs(fract(contour+0.5)-0.5));
	line *= smoothstep(0.002,0.013,delta)*(1.0-smoothstep(0.12,0.36,delta));
	float stepped = (floor(contour)+smoothstep(0.41,0.59,fract(contour)))/5.0;
	float depth = mix(level,stepped,0.42*(1.0-smoothstep(0.12,0.36,delta)));
	vec3 deep = vec3(0.39,0.61,0.65);
	vec3 shelf = mix(vec3(0.65,0.79,0.72),vec3(0.67,0.78,0.75),smoothstep(24.0,70.0,abs(lat)));
	vec3 wash = mix(shelf,deep,smoothstep(0.17,1.05,depth));
	wash += vec3(0.103,0.071,0.038)*(1.0-smoothstep(28.0,86.0,metres));
	return wash-vec3(0.108,0.085,0.056)*line;
}

// Wide translucent washes and the finer tooth of the page are independent
// of the terrain sampling resolution. Keep both registered to the globe.
vec3 chart_stock(vec2 cell,vec3 pigment) {
	vec2 p = cell/8192.0;
	float broad = texture(water_noise,p+0.43).g;
	float small = texture(water_noise,cell/512.0+0.74).g;
	float stain = (broad-0.5)*0.045+(small-0.5)*0.021*smoothstep(0.03,0.09,cell_pixels);
	float grain = texture(water_noise,cell*vec2(0.0234375,0.046875)).g-0.5;
	stain += grain*0.042*smoothstep(0.35,0.82,cell_pixels);
	return pigment + vec3(1.08,1.03,0.83)*stain;
}

float chart_rule(vec2 cell, float spacing) {
	float span = spacing*cell_pixels;
	float weight = smoothstep(80.0,190.0,span)*(1.0-smoothstep(400.0,880.0,span));
	vec2 gap = abs(mod(cell+spacing*0.5,spacing)-spacing*0.5)*cell_pixels;
	float d = min(gap.x,gap.y);
	float crossmark = 1.0-smoothstep(3.8,5.2,max(gap.x,gap.y));
	return weight*(1.0-smoothstep(0.0,0.91,d))*(0.105+0.51*crossmark);
}

// Flat ink washes follow the island's coast and habitat. There is no
// mountain symbol or shaded peak on a walkable stretch of ground.
vec3 chart_terrain(vec2 cell, vec4 field, vec3 meadow, float forest, float phase, float shore) {
	float fine = smoothstep(0.05,0.23,cell_pixels);
	float folds = texture(water_noise,cell/1024.0+phase).g-0.5;
	float glades = (texture(water_noise,cell/256.0-phase).g-0.5)*fine;
	float woods = regional_chart ? (0.22+field.r*0.25+folds*0.81+glades*0.38)*forest : field.r;
	float level = regional_chart ? 0.30 : 0.115;
	float canopy = smoothstep(level-0.024,level+0.024,woods);
	float deep = smoothstep(level+0.15,level+0.21,woods);
	vec3 paper = vec3(0.959,0.875,0.694);
	vec3 pasture = mix(paper,meadow,0.20+0.16*smoothstep(-0.09,0.03,folds));
	vec3 grove = mix(vec3(0.57,0.64,0.43),meadow*vec3(0.65,0.79,0.67),0.27+0.64*deep);
	vec3 ground = mix(pasture,grove,canopy*0.91);
	float sand = regional_chart ? 0.0 : smoothstep(0.24,0.50,field.b);
	ground = mix(ground,paper,max(1.0-smoothstep(2.0,5.0,shore),sand*0.84));
	return ground+vec3(0.4,0.5,0.35)*glades*0.11;
}

vec3 world_map_climate(vec2 cell, vec4 field, vec3 water, vec2 native_point, vec2 uv) {
	float lat = clamp(-cell.y/WORLD_HALF_HEIGHT*90.0,-90.0,90.0);
	float lon = cell.x/WORLD_CIRCUMFERENCE*TAU;
	float phase = mod(climate_seed,997.0)/997.0*TAU;
	float current = sin(lon*3.0+lat*0.031+phase)*cos(lon-lat*0.023)*3.2;
	float temperature = 28.0-57.0*pow(abs(lat)/90.0,1.4)+current;
	float moisture = annual_moisture(lat,lon,phase);
	vec3 meadow = summer_meadow(lat,moisture) + meadow_shift(lat,moisture);
	float forest = smoothstep(-12.0,-2.0,temperature)*mix(0.28,1.0,min(moisture/0.75,1.0));
	forest *= 1.0-smoothstep(66.0,70.0,abs(lat));
	vec2 globe = cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT);
	// Each signed distance field spans six samples on either side of
	// sea level. Register both surveys in cells before drawing one stroke.
	float scale = cell_stride*cell_pixels;
	float shore = (texture(map_contours,uv).r-0.5)*12.0*scale;
	if (shore_mix > 0.0) {
		vec2 relative = cell-other_chart.xy;
		float stride = other_chart.z/float(textureSize(other_contours,0).x);
		if (other_chart.z > WORLD_CIRCUMFERENCE) {
			relative.x = mod(relative.x-stride,WORLD_CIRCUMFERENCE)+stride;
		}
		vec2 other_uv = relative/other_chart.zw;
		float distance_px = (texture(other_contours,other_uv).r-0.5)*12.0*stride*cell_pixels;
		if (all(greaterThanEqual(other_uv,vec2(0.0))) && all(lessThanEqual(other_uv,vec2(1.0)))) {
			shore = mix(shore,distance_px,shore_mix);
		}
	}
	// Correct the interpolated gradient at diagonals and tight inlets
	// so the pen has the same screen width at every sample spacing.
	float slope = length(vec2(dFdx(shore),dFdy(shore)));
	shore /= clamp(slope,0.65,1.5);
	if (backdrop_only || textureSize(map_contours,0).x == 1) { shore = field.a > 0.5 ? 10.0 : -10.0; }
	float land = smoothstep(-0.46,0.46,shore);
	float floe;
	if (regional_chart) {
		vec4 grain = texture(water_noise,globe*vec2(4.0,1.0)+phase);
		float chips = texture(water_noise,globe*vec2(12.0,3.0)-phase).g;
		floe = clamp(0.54*grain.g + 0.26*chips + 0.20*grain.r,0.0,1.0);
		// Survey depth is independent of the measured dry fraction.
		float deep = max(0.0,-texture(world_basin,globe+0.5).r);
		float sounding = sqrt(deep/2560.0)*(1.0-field.b)+field.g;
		water = chart_sea(globe,sounding*sounding*2560.0,lat);
		float distant = 1.0-smoothstep(0.005,0.045,cell_pixels);
		land = mix(land,1.0-pow(1.0-field.a,4.0),distant);
	} else {
		floe = water_ice_pack_field(native_point);
	}
	vec3 ground = vec3(0.0);
	if (land > 0.0) {
		ground = chart_terrain(cell,field,meadow,forest,phase,shore);
	}
	// Minute and degree subdivisions of the cylindrical chart.
	float degree = WORLD_CIRCUMFERENCE/360.0;
	float rules = chart_rule(cell,degree*0.25)+chart_rule(cell,degree)
		+chart_rule(cell,degree*5.0)+chart_rule(cell,degree*15.0)+chart_rule(cell,degree*60.0);
	water = mix(water,vec3(0.28,0.28,0.20),rules*0.88);
	// Eight days of ocean thermal storage. The map uses the mean seasonal
	// temperature; the native surface integrates the same interval explicitly.
	float amplitude = mix(1.5,12.0,abs(lat)/90.0);
	float seasonal = temperature+sin(TAU*((world_solar_days-3.75)/96.0-0.08))*sign(lat)*amplitude;
	float snow = (1.0-smoothstep(-7.0,0.0,seasonal))*mix(0.55,1.0,moisture);
	if (!climate_auto_weather) { snow = weather_snow_cover; }
	ground = mix(ground,vec3(0.79,0.85,0.87),snow);
	float pack = (1.0-smoothstep(-12.0,-2.0,seasonal))*smoothstep(48.0,70.0,abs(lat));
	if (!climate_auto_weather) { pack = weather_ice; }
	float edge = pack - (0.18+floe*0.73);
	vec3 ice = mix(vec3(0.58,0.73,0.78),vec3(0.80,0.87,0.90),snow);
	if (regional_chart) {
		ice = mix(vec3(0.53,0.73,0.80),vec3(0.88,0.93,0.91),smoothstep(0.02,0.14,edge));
		ice -= vec3(0.11,0.06,0.04)*smoothstep(0.54,0.64,floe);
		water = mix(water,vec3(0.35,0.62,0.71),smoothstep(-0.15,0.0,edge)*0.65);
	}
	water = mix(water,ice,smoothstep(-0.06,0.06,edge));
	// A continuous pen stroke at actual sea level. Keep the finer water
	// engraving broken and partial, like short hatches on a printed chart.
	float detail = smoothstep(0.012,0.08,cell_pixels)*smoothstep(0.22,0.68,scale);
	vec3 ink = vec3(0.19,0.22,0.182);
	vec3 ivory = vec3(0.98,0.919,0.746);
	float nib = texture(water_noise,cell/256.0+phase).g;
	const float edge_width = 0.68;
	float tide = smoothstep(0.12,1.7,-shore)*(1.0-smoothstep(1.0,4.4,-shore));
	float bank = smoothstep(0.41,0.68,nib);
	float washes = smoothstep(0.67,1.02,scale);
	water = mix(water,ivory,tide*detail*washes*(0.30+0.48*bank));
	float ripple = 1.0-smoothstep(0.02,0.79,abs(shore+1.62+1.24*nib));
	water = mix(water,ink,detail*washes*ripple*(0.18+0.26*bank));
	vec3 pigment = mix(water,ground,land);
	float pen = 1.0-smoothstep(edge_width-0.48,edge_width+0.49,abs(shore+0.035));
	pigment = mix(pigment,ink,pen*detail);
	pigment = chart_stock(cell,pigment);
	if (!geographic_climate) { return surface_radiance(pigment); }
	// Evaluate illumination at this longitude. The camera's sun, cloud and
	// night exposure have already been applied in the native pass and must
	// never dim the sunlit half of the planet when the camera crosses dusk.
	if (!lighting_enabled) { return pigment; }
	float hour_angle = fract(world_solar_days) * TAU + lon - PI;
	float declination = radians(23.44) * sin(TAU * world_solar_days / 96.0);
	float up = sin(radians(lat)) * sin(declination) + cos(radians(lat)) * cos(declination) * cos(hour_angle);
	float dusk = smoothstep(-0.48,0.48,sin(hour_angle));
	float polar = smoothstep(45.0,78.0,abs(lat));
	float lunar = 0.5 + 0.5 * cos(TAU * world_solar_days / 12.0);
	// Keep soundings readable in moonlight. Twilight is a narrow reflection
	// of the sky, warm in the west and pale gold to the east.
	vec3 midnight = pigment * vec3(0.52,0.63,0.79) * mix(0.87,1.0,lunar) + vec3(0.011,0.032,0.062);
	midnight += vec3(0.045,0.043,0.021)*land;
	vec3 day = pigment * mix(vec3(0.86,0.86,0.91),vec3(1.022,1.01,0.984),smoothstep(0.03,0.73,up));
	vec3 lit = mix(midnight, day, smoothstep(-0.17,0.25,up));
	float low = 1.0 - smoothstep(0.0,0.28,abs(up-0.065));
	vec3 colour = mix(vec3(1.0,0.79,0.59),vec3(1.0,0.56,0.37),dusk);
	lit = mix(lit,colour, low * (0.16 - 0.06 * polar) * (1.0 - 0.34 * land));
	return lit;
}
