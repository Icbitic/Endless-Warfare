shader_type spatial;
render_mode cull_disabled, unshaded;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform float cloud_coverage = 0.42;
uniform float cloud_scale = 72.0;
uniform float cloud_speed = 2.5;
uniform vec2 cloud_direction = vec2(0.943858, 0.330350);
uniform float cloud_altitude = 111.580595;

void vertex() {
	if (INSTANCE_CUSTOM.w > cloud_coverage || cloud_coverage <= 0.0) {
		VERTEX = vec3(0.0); // Degenerate triangles cast nothing; no alpha noise.
	} else {
		float clock = environmental_animation ? (animation_time < 0.0 ? TIME : animation_time) : 0.0;
		clock = floor(clock * 12.0) / 12.0;
		// A periodic field lets clouds cross its bounds seamlessly. Adjacent
		// field instances share the same geometry and wind, including offscreen.
		vec2 moved = mod(INSTANCE_CUSTOM.xy + cloud_direction * cloud_speed * clock, vec2(2048.0));
		vec2 offset = moved - INSTANCE_CUSTOM.xy;
		float angle = (INSTANCE_CUSTOM.z - 0.5) * 1.4;
		VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
		float swell = 0.96 + sin(clock * cloud_speed * TAU / 240.0 + INSTANCE_CUSTOM.z * TAU) * 0.04;
		VERTEX.xz *= cloud_scale / 72.0 * swell;
		VERTEX.x += offset.x / length(MODEL_MATRIX[0].xyz);
		VERTEX.z += offset.y * 1.2207745888 / length(MODEL_MATRIX[2].xyz);
		VERTEX.y += cloud_altitude / length(MODEL_MATRIX[1].xyz);
	}
}
