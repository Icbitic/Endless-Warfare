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
uniform bool has_survey = false;
uniform sampler2D coast_index : filter_nearest, repeat_disable;
uniform sampler2D coast_tiles : filter_linear, repeat_disable;
uniform sampler2D coast_coverage : filter_linear_mipmap, repeat_disable;
uniform sampler2D other_contours : filter_linear, repeat_disable;
uniform vec4 other_chart = vec4(0.0,0.0,1.0,1.0);
uniform float shore_mix = 0.0;
uniform sampler2D world_basin : filter_linear, repeat_enable;
const float WORLD_CIRCUMFERENCE = 1572864.0;
const float WORLD_HALF_HEIGHT = 196608.0;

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

// Prussian blue and verdigris over cream chart stock. Soundings and the
// narrow depth contours are tied to the sea floor, including at the date line.
vec3 chart_sea(vec2 globe, float metres, float lat) {
	float level = sqrt(max(metres,0.0)/2100.0);
	float contour = level*4.0;
	float delta = fwidth(contour);
	float line = 1.0-smoothstep(0.0,max(0.002,delta*1.16),abs(fract(contour+0.5)-0.5));
	line *= smoothstep(0.001,0.01,delta)*(1.0-smoothstep(0.09,0.28,delta));
	line *= mix(0.28,1.0,smoothstep(0.004,0.025,cell_pixels))*(1.0-smoothstep(0.55,0.97,level));
	vec3 shelf = mix(vec3(0.67,0.795,0.726),vec3(0.68,0.791,0.79),smoothstep(24.0,70.0,abs(lat)));
	shelf = mix(shelf,vec3(0.45,0.70,0.71),0.74*(1.0-smoothstep(450.0,1550.0,map_span)));
	vec3 middle = vec3(0.415,0.651,0.667);
	vec3 deep = vec3(0.219,0.434,0.527);
	vec3 wash = mix(shelf,middle,smoothstep(0.06,0.58,level));
	wash = mix(wash,deep,smoothstep(0.42,1.01,level));
	// Individual sand banks belong on the pilot sheet. On a folded
	// chart the same banks read as a uniform tint over the shelf.
	float local = smoothstep(0.004,0.044,cell_pixels);
	wash += vec3(0.087,0.062,0.038)*(1.0-smoothstep(18.0,78.0,metres))*local;
	wash = mix(mix(deep,middle,0.67),wash,mix(0.52,1.0,local));
	return wash-vec3(0.127,0.102,0.080)*line;
}

// Wide translucent washes and the finer tooth of the page are independent
// of the terrain sampling resolution. Keep both registered to the globe.
vec3 chart_stock(vec2 cell,vec3 pigment) {
	vec2 p = cell/8192.0;
	float broad = texture(water_noise,p+0.43).g;
	float small = texture(water_noise,cell/512.0+0.74).g;
	float stain = (broad-0.5)*0.034*smoothstep(0.011,0.034,cell_pixels);
	stain += (small-0.5)*0.021*smoothstep(0.08,0.27,cell_pixels);
	stain += (texture(water_noise,cell/65536.0+0.15).g-0.5)*0.027;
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
	return weight*(1.0-smoothstep(0.0,0.91,d))*(0.135+0.58*crossmark);
}

// Keep the survey registered to the actual streets. The inner outline
// follows the outer wall of the block and the edges of open courtyards.
vec3 chart_block(vec3 ground, vec2 uv) {
	vec2 size = vec2(textureSize(architecture,0));
	vec2 site = uv*architecture_uv.xy+architecture_uv.zw;
	vec4 plan = texture(architecture,site);
	float paved = max(plan.r,plan.g);
	float path = smoothstep(0.43,0.66,paved);
	float wall = smoothstep(0.39,0.61,plan.b);
	float house = smoothstep(0.38,0.62,plan.a);
	float inner = smoothstep(0.57,0.92,plan.a);
	float shade = texture(architecture,site-vec2(0.24,0.38)/size).a;
	ground = mix(ground,vec3(0.71,0.56,0.35),smoothstep(0.28,0.46,paved)*0.72);
	ground = mix(ground,vec3(0.96,0.84,0.60),path);
	ground = mix(ground,vec3(0.53,0.39,0.26),wall);
	ground *= 1.0-0.23*shade;
	return mix(ground,mix(vec3(0.33,0.22,0.17),vec3(0.73,0.41,0.26),inner),house);
}

// Surveyed elevation bands and stand density. Average neighbouring plots
// before applying ink so isolated tree samples don't turn into green dots.
vec3 chart_terrain(vec2 cell, vec2 uv, vec4 field, vec3 meadow, float forest, float phase, float shore, float snow) {
	float fine = smoothstep(0.055,0.24,cell_pixels);
	float folds = texture(water_noise,cell/1024.0+phase).g-0.5;
	float glades = (texture(water_noise,cell/256.0-phase).g-0.5)*fine;
	float height = regional_chart ? field.r*170.0 : max(0.0,(field.a-0.5)*512.0);
	float slope = 0.0;
	float local_ink = !regional_chart ? 1.0-smoothstep(640.0,1420.0,map_span) : 0.0;
	float dunes = field.b;
	float woods = (0.45+0.44*clamp(height/158.0,0.0,1.0)+folds*0.72+glades*0.20)*forest*forest;
	if (regional_chart && cell_stride <= 64.0) {
		// The red channel is the mean dry height in metres / 170.
		// Use the same north-west light on both sides of a zoom change.
		vec2 texel = 1.0/vec2(textureSize(fields,0));
		float cross_slope = texture(fields,uv+vec2(texel.x,0.0)).r - texture(fields,uv-vec2(texel.x,0.0)).r;
		cross_slope += texture(fields,uv+vec2(0.0,texel.y)).r - texture(fields,uv-vec2(0.0,texel.y)).r;
		slope = clamp(cross_slope*210.0/cell_stride,-1.0,1.0)*(1.0-smoothstep(16000.0,40000.0,map_span));
	} else if (!regional_chart) {
		// Sample one connected neighbourhood. Wide axial taps made
		// four copies of each isolated grove around the actual trees.
		vec2 step_uv = (0.76+local_ink*0.86/cell_stride)/vec2(textureSize(fields,0));
		vec4 nw = texture(fields,uv-step_uv);
		vec4 se = texture(fields,uv+step_uv);
		vec4 plots = nw+se+texture(fields,uv+vec2(step_uv.x,-step_uv.y))
			+texture(fields,uv+vec2(-step_uv.x,step_uv.y));
		dunes = mix(dunes,plots.b*0.25,0.68*local_ink);
		height = mix(height,max(0.0,(plots.a-2.0)*128.0),0.54);
		slope = clamp((se.a-nw.a)*36.0/cell_stride,-1.0,1.0);
		// At close scale the metre field avoids bands from the byte
		// height channel. Keep the width of the lighting sample in metres.
		if (local_ink > 0.0 && ocean_basins) {
			float rise = texture(world_basin,uv+step_uv).r-texture(world_basin,uv-step_uv).r;
			height = mix(height,max(0.0,texture(world_basin,uv).r),local_ink);
			slope = mix(slope,clamp(rise*0.07/(0.76*cell_stride+local_ink*0.86),-1.0,1.0),local_ink);
		}
		// Broad sheets only know the growing climate. As the island
		// resolves, replace that wash with the surveyed plant cover.
		float trees = field.r*0.24+plots.r*0.19;
		float stand = smoothstep(0.028,0.34,trees);
		float regional = smoothstep(1050.0,4300.0,map_span);
		woods = mix(woods*(0.68+0.36*stand)+stand*0.09,woods,regional);
		woods = mix(woods,0.15+0.56*trees+folds*0.23,local_ink);
	}
	float canopy = smoothstep(0.24,0.47,woods);
	float deep = smoothstep(0.59,0.77,woods);
	vec3 paper = vec3(0.965,0.871,0.674);
	vec3 pasture = mix(paper,meadow,0.21+0.27*smoothstep(-0.09,0.12,folds));
	vec3 grove = mix(vec3(0.62,0.7,0.46),meadow*vec3(0.53,0.68,0.61),0.22+0.59*deep);
	vec3 ground = mix(pasture,grove,canopy*0.90);
	float edge_ink = smoothstep(0.29,0.335,woods);
	vec3 stand_ink = mix(vec3(0.56,0.665,0.456),vec3(0.36,0.55,0.411),smoothstep(0.349,0.68,woods));
	ground = mix(ground,mix(pasture,stand_ink,edge_ink),local_ink);
	float sand = regional_chart ? 0.0 : smoothstep(0.24,0.50,dunes);
	// Fine copperplate hatching on the steep, lee side of actual ridges.
	float contour = height/37.0;
	float band = abs(fract(contour+0.5)-0.5);
	float edge = 1.0-smoothstep(0.0,clamp(fwidth(contour),0.003,0.13),band);
	// A magnified world texel has no interior survey for drawing contours.
	edge *= 1.0-smoothstep(16.0,48.0,cell_stride*cell_pixels);
	float hatch = smoothstep(0.25,0.83,sin((mod(cell.x,8.0)-0.67*cell.y+folds*2.0)*TAU/8.0))*smoothstep(0.33,0.66,cell_pixels);
	float strokes = abs(fract((cell.x-0.67*cell.y+folds*2.0)*0.5)-0.5);
	hatch = mix(hatch,1.0-smoothstep(0.018,0.14,strokes),smoothstep(1.2,3.0,cell_pixels));
	float slope_ink = smoothstep(0.22,0.89,-slope)*hatch*fine;
	float upland = smoothstep(7.0,39.0,height);
	float beach = max(1.0-smoothstep(1.5,5.0,shore),sand*0.84);
	ground = mix(ground,paper,beach);
	if (!regional_chart && !backdrop_only && cell_stride <= 2.0) {
		if (textureSize(architecture,0).x > 1) { ground = chart_block(ground,uv); }
	} else if (!regional_chart && !backdrop_only && map_span < 4300.0) {
		// Use district coverage from the coarser surveys.
		vec2 grid = vec2(textureSize(structures,0));
		vec2 pos = uv*grid-0.5;
		vec2 block = floor(pos)+smoothstep(0.21,0.79,fract(pos));
		vec3 district = texture(structures,(block+0.5)/grid).rgb;
		float local = 1.0-smoothstep(2200.0,4300.0,map_span);
		float road = smoothstep(0.06,0.51,district.b);
		float roofs = smoothstep(0.11,0.54,district.g+district.r);
		ground = mix(ground,vec3(0.91,0.71,0.43),0.84*local*road);
		ground = mix(ground,vec3(0.57,0.34,0.22),0.83*local*roofs);
	}
	// Snow changes the paper colour but preserves the surveyed relief.
	ground = mix(ground,vec3(0.79,0.85,0.87),snow);
	upland *= 1.0-beach;
	ground += vec3(0.076,0.069,0.042)*slope*upland;
	ground -= vec3(0.068,0.060,0.045)*(edge*fine*0.8+slope_ink)*upland;
	return ground+vec3(0.4,0.5,0.35)*glades*0.11;
}
// A sparse tile stores 32 x 32 signed distances with one shared vertex on
// each side. Work in survey coordinates so taps wrap across tile boundaries.
float surveyed_coast(vec2 vertex) {
	vec2 tile = (vertex+0.5)/32.0 + vec2(textureSize(coast_index,0))*0.5;
	tile.x = mod(tile.x,float(textureSize(coast_index,0).x));
	vec3 slot = round(texture(coast_index,(floor(tile)+0.5)/vec2(textureSize(coast_index,0))).rgb*255.0);
	vec2 uv = (slot.xy*34.0+1.0+fract(tile)*32.0)/vec2(textureSize(coast_tiles,0));
	return (texture(coast_tiles,uv)[int(slot.z)]-0.5)*12.0;
}

// The same monotone Hermite slopes as the server surface. A lone positive
// vertex has a rounded summit, without overshoot into a submerged interval.
float coast_slope(float a, float b) {
	// Keep even speculative GPU evaluation finite on flats and extrema.
	// Same-sign differences give the harmonic mean, opposite signs cancel.
	return (sign(a)+sign(b))*abs(a*b)/max(abs(a)+abs(b),0.000001);
}

float coast_curve(vec4 h, float t) {
	vec3 d = h.yzw-h.xyz;
	float a = coast_slope(d.x,d.y);
	float b = coast_slope(d.y,d.z);
	return h.y + t*(a + t*(3.0*d.y-2.0*a-b + t*(a+b-2.0*d.y)));
}

float close_coast(vec2 vertex) {
	vec2 p = floor(vertex)-1.0;
	vec2 t = fract(vertex);
	vec4 rows;
	for (int y = 0; y < 4; y++) {
		vec2 q = p+vec2(0.0,float(y));
		rows[y] = coast_curve(vec4(surveyed_coast(q),surveyed_coast(q+vec2(1.0,0.0)),
			surveyed_coast(q+vec2(2.0,0.0)),surveyed_coast(q+vec2(3.0,0.0))),t.x);
	}
	return coast_curve(rows,t.y);
}

// The vertices are 16 m apart. Once a display pixel spans more than
// one vertex, integrate the pen over its footprint on the coast alone.
float coast_distance(vec2 cell, float scale) {
	vec2 vertex = cell/16.0;
	float center = surveyed_coast(vertex)*scale;
	// Only the magnified, near-shore fallback needs a curved reconstruction.
	if (scale > 4.0 && abs(center) < 2.0*scale) {
		float near = 1.0-smoothstep(1.0,2.0,abs(center)/scale);
		center = mix(center,close_coast(vertex)*scale,near*smoothstep(4.0,9.0,scale));
	}
	float weight = smoothstep(0.10,0.24,scale)*(1.0-smoothstep(0.60,1.02,scale));
	if (weight > 0.0 && abs(center) < min(1.6,5.95*scale)) {
		vec2 d = vec2(0.26/scale);
		float mean = surveyed_coast(vertex+d)+surveyed_coast(vertex-d)
			+surveyed_coast(vertex+vec2(d.x,-d.y))+surveyed_coast(vertex+vec2(-d.x,d.y));
		center = mix(center,mean*scale*0.25,weight);
	}
	return center;
}

vec3 chart_radiance(vec3 pigment, float land, float lon, float lat) {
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
	bool surveyed = regional_chart && has_survey;
	if (surveyed) {
		scale = 16.0*cell_pixels;
		shore = coast_distance(cell,scale);
	}
	if (shore_mix > 0.0) {
		vec2 relative = cell-other_chart.xy;
		float stride = other_chart.z/float(textureSize(other_contours,0).x);
		if (other_chart.z > WORLD_CIRCUMFERENCE) {
			if (has_survey) { stride = 256.0; }
			relative.x = mod(relative.x-stride,WORLD_CIRCUMFERENCE)+stride;
		}
		vec2 other_uv = relative/other_chart.zw;
		float distance_px = (texture(other_contours,other_uv).r-0.5)*12.0*stride*cell_pixels;
		if (has_survey && stride >= 16.0) {
			distance_px = coast_distance(cell,16.0*cell_pixels);
		}
		if ((!surveyed || stride < 16.0) && all(greaterThanEqual(other_uv,vec2(0.0))) && all(lessThanEqual(other_uv,vec2(1.0)))) {
			shore = mix(shore,distance_px,shore_mix);
		}
	}
	// Correct the interpolated gradient at diagonals and tight inlets
	// so the pen has the same screen width at every sample spacing.
	float slope = length(vec2(dFdx(shore),dFdy(shore)));
	shore /= clamp(slope,0.65,1.5);
	if (backdrop_only || (!surveyed && textureSize(map_contours,0).x == 1)) { shore = field.a > 0.5 ? 10.0 : -10.0; }
	float land = smoothstep(-0.46,0.46,shore);
	float distant = 0.0;
	float islet = 0.0;
	float floe;
	float ice_scale = regional_chart ? smoothstep(1420.0,4300.0,map_span) : 0.0;
	if (regional_chart) {
		// Use the same wide-area soundings on both sides of the world
		// handoff. Their UVs belong to the globe, never a moving patch.
		float global_wash = smoothstep(16000.0,40000.0,map_span);
		vec4 integrated = field;
		if (surveyed && (global_wash > 0.0 || cell_pixels < 0.018)) {
			vec2 size = vec2(textureSize(coast_coverage,0));
			vec2 pos = vec2(fract(globe.x+0.5),globe.y+0.5);
			float lod = max(0.0,log2(1.0/(256.0*cell_pixels)));
			integrated = textureLod(coast_coverage,(pos*(size-2.0)+1.0)/size,lod);
			field = mix(field,integrated,global_wash);
		}
		vec4 grain = texture(water_noise,globe*vec2(4.0,1.0)+phase);
		float chips = texture(water_noise,globe*vec2(12.0,3.0)-phase).g;
		floe = clamp(0.54*grain.g + 0.26*chips + 0.20*grain.r,0.0,1.0);
		// Survey depth is independent of the measured dry fraction.
		float deep = texture(world_basin,globe+0.5).r*2560.0;
		float sounding = sqrt(deep/2560.0)*(1.0-field.b)+field.g;
		float metres = sounding*sounding*2560.0;
		water = chart_sea(globe,metres,lat);
		if (ice_scale < 1.0) {
			vec2 point = mod(cell,vec2(8192.0))*8.0;
			floe = mix(water_ice_pack_field(point),floe,ice_scale);
		}
		distant = surveyed ? 1.0-smoothstep(0.004,0.018,cell_pixels) : 1.0-smoothstep(0.005,0.045,cell_pixels);
		float area = integrated.a;
		// At less than a pixel across, print a compact mark using the
		// measured fraction of land in the pixel. The shoulder of this
		// same curve carries the ink, including at the world scale.
		float fraction = 1.0-pow(1.0-area,mix(7.0,3.3,smoothstep(0.002,0.01,cell_pixels)));
		islet = smoothstep(0.0,0.14,fraction)*(1.0-smoothstep(0.12,0.55,fraction));
		land = mix(land,fraction,distant);
	} else {
		floe = water_ice_pack_field(native_point);
	}
	// Eight days of ocean thermal storage. The map uses the mean seasonal
	// temperature; the native surface integrates the same interval explicitly.
	float amplitude = mix(1.5,12.0,abs(lat)/90.0);
	float seasonal = temperature+sin(TAU*((world_solar_days-3.75)/96.0-0.08))*sign(lat)*amplitude;
	float snow = (1.0-smoothstep(-7.0,0.0,seasonal))*mix(0.55,1.0,moisture);
	if (!climate_auto_weather) { snow = weather_snow_cover; }
	vec3 ground = vec3(0.0);
	if (land > 0.0) {
		ground = chart_terrain(cell,uv,field,meadow,forest,phase,shore,snow);
	}
	// Minute and degree subdivisions of the cylindrical chart.
	float degree = WORLD_CIRCUMFERENCE/360.0;
	float rules = chart_rule(cell,degree*0.25)+chart_rule(cell,degree)
		+chart_rule(cell,degree*5.0)+chart_rule(cell,degree*15.0)+chart_rule(cell,degree*60.0);
	float pack = (1.0-smoothstep(-12.0,-2.0,seasonal))*smoothstep(48.0,70.0,abs(lat));
	if (!climate_auto_weather) { pack = weather_ice; }
	float edge = pack - (0.18+floe*0.73);
	float frozen = smoothstep(-0.06,0.06,edge);
	vec3 ice = mix(vec3(0.58,0.73,0.78),vec3(0.80,0.87,0.90),snow);
	if (ice_scale > 0.0) {
		vec3 pack_ice = mix(vec3(0.53,0.73,0.80),vec3(0.88,0.93,0.91),smoothstep(0.02,0.14,edge));
		pack_ice -= vec3(0.11,0.06,0.04)*smoothstep(0.54,0.64,floe);
		// Let soundings show through the pale ice wash. When an island
		// is too small for a shoreline, use its measured area as ink.
		ice = mix(ice,mix(water,pack_ice,0.84),ice_scale);
		float small = 1.0-smoothstep(0.004,0.052,cell_pixels);
		ground = mix(ground,vec3(0.143,0.242,0.254),ice_scale*frozen*(0.16*(1.0-smoothstep(0.12,0.29,cell_pixels))+0.61*small));
		water = mix(water,vec3(0.35,0.62,0.71),ice_scale*smoothstep(-0.15,0.0,edge)*0.65);
	}
	water = mix(water,ice,frozen);
	water = mix(water,vec3(0.124,0.239,0.255),rules*mix(0.83,0.39,frozen));
	// A continuous pen stroke at actual sea level. Keep the finer water
	// engraving broken and partial, like short hatches on a printed chart.
	float detail = smoothstep(0.004,0.020,cell_pixels);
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
	float width = edge_width*mix(0.46,1.0,smoothstep(0.018,0.11,cell_pixels));
	float pen = 1.0-smoothstep(width-0.48,width+0.49,abs(shore+0.035));
	pigment = mix(pigment,ink,max(pen*detail,0.47*islet*distant));
	pigment = chart_stock(cell,pigment);
	return chart_radiance(pigment,land,lon,lat);
}
