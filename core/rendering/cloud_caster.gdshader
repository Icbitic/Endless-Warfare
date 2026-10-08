shader_type spatial;
render_mode cull_disabled, unshaded;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform float cloud_coverage = 0.42;
uniform float cloud_scale = 1536.0;
uniform float cloud_speed = 16.0;
uniform vec2 cloud_direction = vec2(0.943858, 0.330350);
uniform float cloud_altitude = 3570.57904;
uniform float cloud_period = 32768.0;

void vertex() {
	if (INSTANCE_CUSTOM.w > cloud_coverage || cloud_coverage <= 0.0) {
		VERTEX = vec3(0.0); // Degenerate triangles cast nothing; no alpha noise.
	} else {
		float clock = environmental_animation ? (animation_time < 0.0 ? TIME : animation_time) : 0.0;
		clock = floor(clock * 12.0) / 12.0;
		// A periodic field lets clouds cross its bounds seamlessly. Adjacent
		// field instances share the same geometry and wind, including offscreen.
		float phase = INSTANCE_CUSTOM.z * TAU;
		float flow = cloud_speed * clock;
		float pace = 0.88 + fract(INSTANCE_CUSTOM.z * 7.31) * 0.24;
		vec2 across = vec2(-cloud_direction.y, cloud_direction.x);
		float meander = (sin(flow * TAU / (cloud_scale * 4.375) + phase) - sin(phase)) * (cloud_scale * 0.0520833);
		vec2 moved = mod(INSTANCE_CUSTOM.xy + cloud_direction * flow * pace + across * meander, vec2(cloud_period));
		vec2 offset = moved - INSTANCE_CUSTOM.xy;
		// Broad, coherent breathing keeps the volume's silhouette readable.
		float swell = 0.97 + sin(flow * TAU / (cloud_scale * 3.125) + phase) * 0.035;
		VERTEX.x += VERTEX.z * sin(flow * TAU / (cloud_scale * 3.958333) + phase) * 0.06;
		VERTEX *= cloud_scale / 96.0;
		VERTEX.xz *= swell;
		float angle = atan(cloud_direction.y, cloud_direction.x) + (INSTANCE_CUSTOM.z - 0.5) * 0.55;
		VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
		VERTEX.x += offset.x / length(MODEL_MATRIX[0].xyz);
		VERTEX.z += offset.y * 1.2207745888 / length(MODEL_MATRIX[2].xyz);
		VERTEX.y += cloud_altitude / length(MODEL_MATRIX[1].xyz);
	}
}
