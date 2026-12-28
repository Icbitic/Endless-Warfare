// Port of Jess Hammer's MIT-licensed WaterShader / WaterMaterial.
// Shallow caustics, opposing-noise glints and intermittent pixel foam share the authored masks.
// RG contains the original caustic masks; BA contains original shoreline poses.
uniform sampler2D water_patterns : filter_linear, repeat_enable;
uniform float water_cell_pixels = 8.0;
uniform float water_detail = 1.0;

#include "res://core/rendering/water_palette.gdshaderinc"

vec3 water_pattern_color(vec3 color, vec2 point, vec2 seed, float t, float pond,
	float height, float depth, float coast_time, float shore_distance, vec3 sun, out vec3 sun_glint, out float foam) {
	// Preserve the moving foam at the bank after fine light patterns
	// and reflected scenery have faded below the map scale.
	if (water_detail <= 0.0 && (height <= 0.0 || pond > 0.5)) {
		sun_glint = vec3(0.0);
		foam = 0.0;
		return color;
	}
	vec2 pixel = floor(point * 2.0) * 0.5;
	// Frequencies close over the floating-origin phase, and rates over the long
	// clock. Pattern sizes retain Jess's original world-pixel proportions.
	float movement = texture(water_noise, pixel * (3277.0 / 65536.0) + vec2(4.0, 2.0) * (t / 240.0) + seed).r;
	// Advect whole groups of curves, then let individual arcs open and
	// close within the group. Keep the motion slower over a sheltered pond.
	float flow = t * TAU / 16.0;
	vec2 refract = vec2(sin(flow + movement * 2.4), cos(flow + movement * 2.4));
	// Follow an underwater ray back to the surface. The reciprocal
	// index of water bends grazing light toward the vertical. Cap the
	// optical path where the shallow pattern has already faded out.
	vec2 ray = sun.xz * 0.75;
	vec2 entry = ray * inversesqrt(max(0.01,1.0 - dot(ray,ray))) * min(depth,32.0);
	// Move the light between neighbouring mask samples. Its receiver
	// stays on the same world pixel at every camera scale.
	vec2 masks = texture(water_patterns, (pixel + entry) * (286.0 / 65536.0)
		+ refract * mix(0.009, 0.004, pond) + seed).rg;
	vec4 caustic = vec4(0.72, 0.86, 0.76, masks.r * 0.37);
	vec4 highlight = vec4(0.85, 0.92, 0.84, masks.g * 0.53);
	vec4 marks = mix(caustic, highlight, highlight.a);
	float fade = texture(water_noise, pixel * (66.0 / 65536.0) + vec2(t * (7.0 / 240.0)) + seed).g;
	// Only sunlit shallows reveal the lacy seabed. Darker channels carry
	// occasional sky glints, with quiet water between them.
	float shelf = 1.0 - smoothstep(5.0, 32.0, depth);
	float clear_surface = (1.0 - 0.86 * weather_rain) * (1.0 - 0.63 * weather_snow);
	float sunlit = smoothstep(0.06,0.68,sun.y) * (1.0 - world_twilight.a);
	float beam = clear_surface * sunlit;
	// Keep adjacent arcs connected over sunlit sand. Only a few crossings
	// brighten together as a swell passes, and pond water stays quieter.
	float broken_arc = smoothstep(0.37, 0.68, 0.32 * movement + 0.68 * fade);
	marks.a *= mix(0.16, 1.09, beam) * mix(0.14, 0.88, shelf) * mix(0.28, 1.0, broken_arc) * mix(0.76, 1.0, fade);

	vec2 specular_uv = pixel * (459.0 / 65536.0) + seed;
	float base = texture(water_noise, specular_uv - vec2(t * (7.0 / 240.0))).b;
	float blend = texture(water_noise, specular_uv + vec2(t * (7.0 / 240.0))).a;
	float overlay = base < 0.5 ? 2.0 * base * blend : 1.0 - 2.0 * (1.0 - blend) * (1.0 - base);
	float glint = (1.0 - smoothstep(0.10, 0.20, overlay)) * max(masks.g, masks.r * 0.18) * 0.64;
	// Fade high-frequency ink continuously before native pixels become tiny.
	// The authored shore wave remains full strength, including its wet margin.
	float fine = water_detail * smoothstep(4.0,12.0,water_cell_pixels);
	glint *= mix(0.10,1.0,fine);
	marks = mix(marks, vec4(0.89, 0.96, 0.91, glint), glint);
	marks.a *= water_detail * mix(0.08,1.0,fine);
	vec3 bed = color;
	color = mix(color, marks.rgb, marks.a * mix(1.0, 0.43, pond));

	// Long, broken facets pick up a low sky. Only the light on each crest
	// changes, so panning cannot drag a reflection along with the camera.
	if (geographic_climate && fine > 0.0) {
		float grazing = 1.0 - smoothstep(0.15,0.59,sun.y);
		float night = world_twilight.a;
		vec2 band = pixel * (vec2(512.0,4683.0) / 65536.0) + seed;
		float facets = texture(water_noise,band + vec2(3.0,0.0) * (t / 240.0)).g;
		float face = smoothstep(0.692,0.81,facets);
		float light = smoothstep(0.49,0.72,fade * 0.80 + overlay * 0.20);
		float strength = 0.19 + grazing * 0.72 + night * 0.62;
		vec3 gleam = mix(vec3(0.90,1.0,0.97),vec3(1.0,0.91,0.65),grazing);
		gleam = mix(gleam,vec3(0.72,0.93,1.0),night);
		float reflection = face * light * strength * clear_surface * fine;
		color = mix(color,gleam,clamp(reflection,0.0,0.98) * mix(1.0,0.42,pond));
	}
	// Only the direct sun lights caustics and gold facets. Moonlit water
	// and diffuse sky stay visible when a tree blocks the sun.
	sun_glint = max(vec3(0.0), color - bed) * (1.0 - world_twilight.a);

	// A shallow swell gathers a narrow broken crest before reaching the bank.
	// Its dark trough is weaker and a fraction further out to sea. Both inks
	// follow the measured coastline in native pixels, including round corners.
	if (fine > 0.0 && pond < 0.5 && shore_distance > 0.0 && shore_distance < 22.0) {
		float shoal = smoothstep(0.5, 3.0, shore_distance) * (1.0 - smoothstep(10.0, 22.0, shore_distance));
		float position = fract(shore_distance / 15.0 + coast_time / 2.5 + fade * 0.24);
		float crest = 1.0 - smoothstep(0.016, 0.048, abs(position - 0.5));
		float trough = 1.0 - smoothstep(0.035, 0.085, abs(position - 0.59));
		// Let individual swells brighten along just part of the bank.
		float crest_light = 0.25 * fade + 0.35 * movement + 0.40 * overlay;
		float reach = shoal * shelf * fine * smoothstep(0.43, 0.66, crest_light);
		vec3 ripple = mix(vec3(1.0), vec3(0.87, 0.94, 0.96), trough * reach);
		float white = crest * reach * 0.58;
		color = mix(color * ripple, vec3(0.82, 0.91, 0.83), white);
		sun_glint *= ripple * (1.0 - white);
	}

	// Jess uses the shoreline texture's grey height for the foam wave. A stable
	// phase offset keeps adjoining tiles together and closes the long clock.
	foam = 0.0;
	// The threshold is always positive, so a zero-height full-water tile
	// cannot generate foam. Pond foam is also identically zero.
	if (!water_fast_paths || (height > 0.0 && pond < 0.5)) {
		float variation = texture(water_noise, pixel * (5.0 / 65536.0) + seed).r;
		float wave = sin(TAU * (coast_time / 2.5 + variation * 0.8) - height * 18.0);
		float threshold = 0.25 + wave * 0.15;
		foam = ceil(clamp(height - threshold, 0.0, 0.4) * 3.5) / 3.5 * (1.0 - pond);
	}
	// The wash wets the whole margin. Only short stretches catch the light.
	float crest = smoothstep(0.31, 0.69, movement * 0.65 + fade * 0.35);
	float wash = foam * mix(0.10, 0.78, crest);
	sun_glint *= 1.0 - wash;
	return mix(color, vec3(0.86, 0.92, 0.81), wash);
}
