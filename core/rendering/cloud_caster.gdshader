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
		// A periodic field lets clouds cross its bounds seamlessly. Adjacent
		// field instances share the same geometry and wind, including offscreen.
		float phase = INSTANCE_CUSTOM.z * TAU;
		float flow = cloud_speed * clock;
		float pace = 0.96 + fract(INSTANCE_CUSTOM.z * 7.31) * 0.08;
		vec2 across = vec2(-cloud_direction.y, cloud_direction.x);
		float meander = (sin(flow * TAU / (cloud_scale * 4.375) + phase) - sin(phase)) * (cloud_scale * 0.0520833);
		vec2 moved = mod(INSTANCE_CUSTOM.xy + cloud_direction * flow * pace + across * meander, vec2(cloud_period));
		vec2 offset = moved - INSTANCE_CUSTOM.xy;
		// Each closed puff evolves coherently. The centers move much less than
		// their contours, giving slow condensation/shear without noisy vertices,
		// a globally pulsing silhouette or mesh rebuilds.
		vec3 center = CUSTOM0.xyz;
		vec3 puff = VERTEX - center;
		float detail = fract(INSTANCE_CUSTOM.z * 19.73 + CUSTOM0.w * 7.13);
		float puff_phase = CUSTOM0.w * TAU + phase;
		float evolution = flow * TAU / (cloud_scale * 1.125);
		float growth = 0.87 + detail * 0.24 + sin(evolution + puff_phase) * 0.075;
		puff.xz *= vec2(growth, growth * (0.88 + detail * 0.22));
		puff.y *= 0.90 + detail * 0.20;
		center.x += (detail - 0.5) * 0.09;
		center.z += (fract(detail * 5.31) - 0.5) * 0.09;
		center.z += sin(evolution * 0.5 + puff_phase) * 0.025;
		VERTEX = center + puff;
		VERTEX.x += VERTEX.z * sin(flow * TAU / (cloud_scale * 4.0) + phase) * 0.08;
		VERTEX *= cloud_scale / 96.0;
		float heading = dot(cloud_direction, cloud_direction) > 0.001 ? atan(cloud_direction.y, cloud_direction.x) : 0.0;
		float angle = heading + (INSTANCE_CUSTOM.z - 0.5) * 0.55;
		VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
		VERTEX.x += offset.x / length(MODEL_MATRIX[0].xyz);
		VERTEX.z += offset.y * 1.2207745888 / length(MODEL_MATRIX[2].xyz);
		VERTEX.y += cloud_altitude / length(MODEL_MATRIX[1].xyz);
	}
}
