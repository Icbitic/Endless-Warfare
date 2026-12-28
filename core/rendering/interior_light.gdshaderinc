uniform bool street_lights = false;

#include "res://core/rendering/fixture_light.gdshaderinc"

// The nine-by-nine source field is one-based. Zero means unlit.
const int LIGHT_HERE = 41;

ivec2 indoor_offset(int code) {
	int k = code - 1;
	return ivec2(k % 9 - 4, k / 9 - 4);
}

// Only light a wall face adjoining floor on the source side. Following
// both the source and the floor mask prevents bars at tile boundaries.
float wall_spill(int code, vec2 uv, int floor_mask) {
	if (code == 0) { return 0.0; }
	ivec2 ray = indoor_offset(code);
	float reach = 0.0;
	if (ray.x != 0 && (floor_mask & (ray.x < 0 ? 8 : 32)) != 0) {
		reach = max(reach, uv.x * sign(float(ray.x)));
	}
	if (ray.y != 0 && (floor_mask & (ray.y < 0 ? 2 : 128)) != 0) {
		reach = max(reach, uv.y * sign(float(ray.y)));
	}
	return smoothstep(0.19,0.42,reach) * 0.82;
}

// Reproject a short section of the floor-to-flame ray at the camera's
// 55 degree pitch. Only direct light is intercepted. The floor
// behind a bed still receives light scattered back from the room.
float furniture_shade(ivec2 texel, vec3 ray, ivec2 offset) {
	float height = ray.y * 0.5735764;
	vec2 spread = (ray.xz - vec2(0.0,height))*16.0;
	float length_px = max(1.0,length(spread));
	float segment = min(0.82,24.0/length_px);
	// Both endpoints include the two-cell halo. Skip the light's own casing.
	ivec2 start = texel + ivec2(32);
	ivec2 source = start/16 + offset;
	float shade = 0.0;
	for (int i = 0; i < 6; i++) {
		float t = (float(i)+0.5)*(segment/6.0);
		ivec2 tap = start + ivec2(floor(0.5 + spread*t));
		ivec2 tile = tap/16;
		if (tile == source) { continue; }
		ivec2 p = tile + ivec2(0,ISLAND_GROUND_PIXELS);
		int part = int(round(texelFetch(island_ground_field,p,0).a*255.0))-1;
		if (part < 0) { continue; }
		ivec2 uv = furnishing_pixel(part,tap & ivec2(15));
		float blocked = smoothstep(0.0,0.075,furnishing_relief(uv).a-height*t);
		shade = max(shade,blocked*(1.0-smoothstep(5.0,24.0,length_px*t)));
	}
	return shade;
}

// SettlementDetails stores the nearest reachable source of each type in
// a nine by nine neighbourhood. Evaluate on the native texel centre so
// camera motion and chunk ownership never affect the pool of light.
float indoor_source(ivec2 texel, int code, vec3 point, vec3 normal, float height, float reach) {
	if (code == 0) { return 0.0; }
	ivec2 offset = indoor_offset(code);
	// The wick and embers sit forward of the tile centre.
	vec3 ray = vec3(float(offset.x), height, float(offset.y)+0.25) - point;
	float d2 = dot(ray, ray);
	float falloff = max(0.0, 1.0 - d2 / (reach * reach));
	float incidence = max(0.0, dot(ray, normal) * inversesqrt(max(d2, 0.01)));
	float light = painted_light((0.18 + 0.82 * incidence) * falloff * falloff);
	if (point.y == 0.0 && light > 0.0 && code != LIGHT_HERE) {
		light *= 1.0 - 0.69 * furniture_shade(texel,ray,offset);
	}
	return light * mix(1.0,wick_energy(texel/16 + offset),world_twilight.w);
}

// Each room stores its indirect lamp and hearth irradiance separately.
// Sample at native pixel centres. The four wall faces never share light.
vec2 room_bounce(ivec2 lookup, vec2 uv, int wall) {
	vec4 lamp = texelFetch(island_ground_field, lookup + ivec2(ISLAND_GROUND_SIZE, 0), 0);
	vec4 stove = texelFetch(island_ground_field, lookup + ivec2(ISLAND_GROUND_SIZE * 2, 0), 0);
	vec4 weights;
	if (wall >= 0) {
		weights = smoothstep(vec4(0.07),vec4(0.40),vec4(-uv.y,-uv.x,uv.x,uv.y));
		// Only faces open to a lit room share a corner. Counting the
		// solid ends of each tile would notch a long straight wall.
		weights *= sign(lamp + stove);
		weights *= 0.82 / max(1.0,dot(weights,vec4(1.0)));
	} else {
		vec2 t = uv + 0.5;
		weights = vec2(1.0 - t.x, t.x).xyxy * vec2(1.0 - t.y, t.y).xxyy;
	}
	return vec2(dot(lamp,weights),dot(stove,weights));
}

vec3 room_light(vec2 local, vec3 surface, float rise, inout vec3 pigment, int wall) {
	ivec2 texel = ivec2(floor(local * 2.0));
	ivec2 lookup = texel / 16 + ivec2(ISLAND_GROUND_SIZE, ISLAND_GROUND_PIXELS);
	ivec4 sources = ivec4(round(texelFetch(island_ground_field, lookup, 0) * 255.0));
	vec2 local_pixel = vec2(texel & ivec2(15)) + 0.5;
	vec2 uv = (local_pixel - 8.0) / 16.0;
	vec2 indirect = room_bounce(lookup, uv, wall);
	if (all(equal(sources.rg, ivec2(0))) && indirect.x + indirect.y == 0.0) { return vec3(0.0); }
	vec3 point = vec3(uv.x, rise * 0.1089654, uv.y + rise / 16.0);
	float lamp = indoor_source(texel,sources.r, point, surface, 1.0, 4.02);
	float stove = indoor_source(texel,sources.g, point, surface, 0.52, 3.52);
	if (wall >= 0) {
		lamp *= wall_spill(sources.r, uv, wall);
		stove *= wall_spill(sources.g, uv, wall);
	}
	float dusk = world_twilight.w;
	vec3 light = lamp * mix(vec3(0.62,0.32,0.11), vec3(1.64,1.02,0.39), dusk)
		+ stove * mix(vec3(0.53,0.19,0.05), vec3(1.58,0.79,0.205), dusk);
	// The light reflected back from the room is softer and steadier than
	// the direct light. Keep the flame and lit faces at the top of the ramp.
	vec3 bounce = indirect.x * vec3(0.58,0.368,0.166) + indirect.y * vec3(0.52,0.282,0.126);
	// A ceiling returns a broad, warm fill. The floor returns less.
	// A vertical face sees half of each hemisphere. Use the authored
	// relief here so a stool's legs keep their depth far from a lamp.
	if (rise > 0.0) {
		float ceiling = 0.5 + 0.5 * surface.y;
		bounce *= mix(vec3(0.48,0.37,0.28),vec3(1.12,1.11,1.10),ceiling);
	}
	bounce *= mix(0.12,1.0,dusk);
	light *= 1.0 - 0.19 * dusk;
	light += bounce;
	// The top of the lamp tile includes exposed floor. Only raised wick
	// and coal pixels emit. Boards showing through receive light as usual.
	vec3 glow = vec3(0.0);
	if (sources.r == LIGHT_HERE && rise > 0.0 && local_pixel.y < 7.0 && pigment.r > 0.4) {
		glow = vec3(0.74,0.39,0.10) * pigment.r;
	} else if (sources.g == LIGHT_HERE && rise > 0.0 && pigment.r > 0.17 && pigment.r > pigment.b * 3.0) {
		glow = vec3(0.82,0.22,0.03) * pigment.r;
	}
	vec3 reflected = pigment * light + glow * mix(1.0,wick_energy(texel/16),dusk);
	// Warm walls screen the much colder sky. Only dim the sky component.
	pigment *= vec3(1.0) - vec3(0.18,0.32,0.66) * (dusk * smoothstep(0.0,0.44,indirect.x + indirect.y));
	return reflected;
}

// Light scattered by the room leaves through two small panes. The
// receiving ground and the upright glass face each other at grazing
// angles. Include both cosines and the falloff with squared distance.
vec3 sill_light(ivec2 pane, vec2 uv, vec3 pigment, float rain, float wet, vec2 ripple) {
	int code = pane.x - 128;
	int axis = code & 3;
	vec2 p = (axis == 1 || axis == 2) ? uv.yx : uv;
	p.y = 0.74 + float(code / 12) + (axis < 2 ? -p.y : p.y);
	p.x += float((code / 4) % 3 - 1);
	vec2 dx = (p.xx + vec2(-0.195,0.195)) * 1.18;
	vec2 d2 = dx * dx + vec2(0.44 + p.y*p.y);
	vec2 incident = vec2(0.265*p.y) / (d2 * d2);
	// The centre bar casts a short soft shadow nearest the glass.
	float bar = (1.0-smoothstep(0.035,0.115,abs(p.x))) * (1.0-smoothstep(0.24,0.95,p.y));
	float amount = (1.0 - 0.55*bar) * (incident.x + incident.y) * (float(pane.y)/255.0);
	amount *= 1.0 - smoothstep(0.88,1.49,abs(p.x));
	amount *= 1.0 - smoothstep(1.34,2.22,p.y);
	vec3 diffuse = (pigment + vec3(0.025,0.013,0.006)) * vec3(0.56,0.283,0.111) * painted_light(amount);
	// Only the face towards the camera can appear in wet ground. Project
	// the two panes below the sill. Use the puddle's existing refraction
	// for motion, and broken native rows on rain-darkened soil.
	if (axis == 3 && rain > 0.0) {
		p += ripple;
		float row = floor(p.y * 16.0);
		float grain = sin(row * 3.79 + 1.63);
		float x = abs(abs(p.x + 0.031 * grain) - 0.196);
		float panes = 1.0 - smoothstep(0.062,0.170,x);
		float falloff = 1.0 - smoothstep(0.37,1.05,p.y);
		float glint = 0.48 + 0.33 * grain + 0.19 * sin(row * 2.3 + sign(p.x));
		float reflection = panes * falloff * glint * float(pane.y) / 255.0;
		diffuse += vec3(1.0,0.53,0.195) * painted_light(reflection) * (0.120 * rain + 0.23 * wet);
	}
	return diffuse;
}

// B carries a little real light under a closed door. Leave the door leaf,
// handle and frame untouched. A stores only outdoor emitters.
vec3 street_light(vec2 local, vec3 pigment, float rain, float wet, vec2 ripple) {
	ivec2 texel = ivec2(floor(local * 2.0));
	ivec2 lookup = texel / 16 + ivec2(ISLAND_GROUND_SIZE, ISLAND_GROUND_PIXELS);
	ivec4 field = ivec4(round(texelFetch(island_ground_field, lookup, 0) * 255.0));
	ivec2 lights = field.ba;
	if (lights.x == 0 && lights.y == 0 && field.r < 128) { return vec3(0.0); }
	vec2 uv = (vec2(texel & ivec2(15)) - 7.5) / 16.0;
	vec3 result = field.r >= 128 ? sill_light(field.rg, uv, pigment, rain, wet, ripple) : vec3(0.0);
	if (lights.x != 0) {
		vec2 p = (lights.x & 2) != 0 ? uv.yx : uv;
		float dist = 0.5 + ((lights.x & 1) != 0 ? -p.y : p.y);
		float reach = max(0.0, 1.0 - dist * 5.0 - p.x*p.x * 4.0);
		float light = painted_light(float(lights.x / 4) / 15.0 * reach * reach);
		result += pigment * vec3(1.0,0.51,0.16) * light;
	}
	if (lights.y != 0) {
		bool oven = lights.y <= 49;
		vec3 ray = yard_ray(lights.y,vec3(uv.x,0.0,uv.y));
		vec3 diffuse = yard_light(ray,oven,vec3(0.0,1.0,0.0));
		vec3 spill = (pigment + vec3(0.030,0.012,0.006)) * diffuse;
		// Glints along a rain-soaked path are narrow and broken, with their
		// brighter ends pointing back towards the mouth of the fire.
		if (rain > 0.0 && ray.z < 0.0) {
			ray.xz -= ripple;
			float row = floor(-ray.z * 16.0);
			float glass = sin(row * 3.79 + 1.63);
			float axis = abs(ray.x + 0.056 * glass);
			float shape = 1.0 - smoothstep(0.07,0.31 - glass * 0.10,axis);
			float mark = shape * max(0.0,0.95 + ray.z * 0.38) * (0.53 + glass * 0.45);
			spill += yard_colour(oven) * painted_light(mark) * (rain * 0.11 + wet * 0.23);
		}
		result += spill * wick_energy(texel/16 + yard_offset_cells(lights.y));
	}
	return result * world_twilight.w;
}

// The drawn frame and its projection share two five-pixel panes.
bool sash_bar(int column) { return column == 7 || column == 8; }

// A two-pane sash seen from above. Keep the outer wall rails continuous.
// The glass borrows its night colour from the inside face of this wall.
vec4 sash_glass(ivec2 lookup, ivec2 p, ivec4 apertures, vec3 ink, vec2 sun, inout vec3 radiance) {
	bool vertical = apertures.g + apertures.b > 0;
	if (vertical) { p = p.yx; }
	if (p.x < 1 || p.x > 14 || p.y < 4 || p.y > 11) { return vec4(0.0); }
	if (p.y == 11) { return vec4(ink * 1.52,0.0); }
	if (p.y == 4 || p.y == 10 || p.x == 1 || p.x == 14) { return vec4(ink * 0.43,0.0); }
	if (sash_bar(p.x)) { return vec4(ink * (p.x == 7 ? 1.10 : 0.55),0.0); }
	float tone = p.y == 5 ? 0.56 : (p.y == 9 ? 1.19 : 0.93);
	if ((p.x + p.y) % 7 == 3) { tone += 0.38; }
	vec2 face = vec2(apertures.g - apertures.b,apertures.r - apertures.a);
	vec2 warm = room_bounce(lookup,sign(face)*0.48,0);
	vec3 sky = vec3(0.152,0.247,0.269);
	radiance += vec3(0.54,0.245,0.042) * (warm.x+warm.y) * world_twilight.w * tone;
	radiance += sky_light(sky) * tone * mix(1.0,0.05,world_twilight.w) * world_ambient_strength;
	// At night the pane facing the moon catches its light. Let the
	// directional pass apply the real light level, colour and shadow.
	float incident = max(0.0,dot(-sign(face),sun));
	return vec4(sky * tone, 2.4 * incident * world_twilight.w);
}

// Trace from the floor or raised furniture to the inner plane of each
// sun-facing wall. Test where the ray passes both the sill and centre bar.
float sash_beam(ivec2 texel, int code, vec3 point, vec3 normal, vec3 sun, bool vertical) {
	if (code == 0) { return 0.0; }
	vec2 dir = vec2(sun.x,sun.z / 1.2207746);
	vec2 axis = vertical ? dir : dir.yx;
	vec2 p = vertical ? point.xz : point.zx;
	vec2 window = vec2(float(code >> 4)*sign(axis.x), float((code & 15) - 8));
	float travel = (abs(window.x) - 0.30 - sign(axis.x)*p.x) / max(abs(axis.x),0.01);
	float z = point.y + travel*sun.y;
	float u = p.y + travel*axis.y - window.y;
	// Trace one ray from the centre of the native receiver pixel. The
	// sill, jambs and bar completely block direct light. Diffuse room
	// light remains continuous and independent of this visibility test.
	int column = int(floor(u * 16.0 + 8.0));
	if (travel < 0.0 || z < 0.36 || z >= 1.16 || column < 2 || column > 13 || sash_bar(column)) {
		return 0.0;
	}
	float beam = smoothstep(0.10,0.48,abs(axis.x)) * (1.0 - smoothstep(4.0,7.0,travel));
	if (point.y == 0.0 && beam > 0.0) {
		vec3 ray = vec3(dir.x,sun.y,dir.y) * travel;
		beam *= 1.0 - 0.75*furniture_shade(texel,ray,ivec2(vertical ? window : window.yx));
	}
	return beam * (0.63+0.37*max(dot(normal,sun),0.0));
}

// Each channel gives the displacement from this cell to a window. The
// projected area of the opening divided by squared distance controls
// diffuse skylight, including when the sun cannot enter directly.
// The finite pane area softens the peak just inside the sill.
vec2 window_fill(ivec4 openings, vec3 point, vec3 sun) {
	vec4 depth = vec4(openings >> ivec4(4)) + vec4(point.z,point.x,-point.x,-point.z) - 0.23;
	vec4 lateral = vec4(openings & ivec4(15)) - 8.0 - point.xzzx;
	float height = 0.76 - point.y;
	vec4 d2 = depth*depth + lateral*lateral + (0.22 + height*height);
	vec4 open_mask = step(vec4(1.0),vec4(openings));
	vec4 area = max(depth,vec4(0.0)) * inversesqrt(d2) / d2 * open_mask;
	float flux = dot(area,vec4(0.65));
	// The sunward panes also put light into the room after the first
	// bounce. Spread it around the projected patch of sunlight, keeping
	// a soft falloff when that patch moves up the far wall.
	vec4 facing = max(vec4(-sun.z,-sun.x,sun.x,sun.z),vec4(0.0)) * open_mask;
	float travel = min(4.0,0.76/max(sun.y,0.15));
	vec4 cross_axis = vec4(sun.x,sun.z/1.2207746,sun.z/1.2207746,sun.x);
	vec4 dx = lateral - travel * cross_axis;
	vec4 dz = depth - travel * facing * vec4(1.0/1.2207746,1.0,1.0,1.0/1.2207746);
	float bounce = dot(facing,1.0 / (1.0 + 0.12 * (dx*dx + dz*dz)));
	return vec2(flux / (1.0 + flux),bounce);
}

float room_daylight(vec2 local, vec3 normal, float rise, vec3 sun, bool wall, float precipitation, inout vec3 pigment, inout vec3 radiance, out bool sash) {
	sash = false;
	if (island_ground_compact()) { return 0.0; }
	ivec2 texel = ivec2(floor(local * 2.0));
	ivec2 lookup = texel / 16 + ivec2(ISLAND_GROUND_SIZE, ISLAND_GROUND_PIXELS);
	ivec4 openings = ivec4(round(texelFetch(island_ground_field,lookup+ivec2(3*ISLAND_GROUND_SIZE,0),0)*255.0));
	if (all(equal(openings,ivec4(0)))) { return 0.0; }
	float transmission = 1.05 - 0.86*smoothstep(0.15,0.88,precipitation);
	ivec2 cell = texel & ivec2(15);
	if (wall) {
		vec4 glass = sash_glass(lookup,cell,openings,pigment,sun.xz,radiance);
		sash = glass.r > 0.0;
		if (sash) { pigment = glass.rgb; }
		return glass.a * transmission;
	}
	vec2 uv = (vec2(cell)-7.5)/16.0;
	vec3 point = vec3(uv.x,rise * 0.1089654,uv.y + rise / 16.0);
	vec2 fill = window_fill(openings,point,sun);
	float sky = painted_light(fill.x);
	radiance += sky_light(pigment * vec3(0.83,0.96,1.06)) *
		sky * world_ambient_strength * mix(0.92,0.09,world_twilight.w);
	// Sun and moon share the directional light. Its energy and colour
	// already include elevation, phase and weather at this location.
	float beam_x = sash_beam(texel,sun.x < 0.0 ? openings.g : openings.b,point,normal,sun,true);
	float beam_z = sash_beam(texel,sun.z < 0.0 ? openings.r : openings.a,point,normal,sun,false);
	// A covered interior trades some direct light for the diffuse fill.
	float warm = 0.145 * fill.y * (1.0 - world_twilight.w);
	return (max(beam_x,beam_z) + warm)*transmission - 0.265;
}
