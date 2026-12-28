shader_type spatial;
render_mode blend_add, depth_test_disabled, depth_draw_never, cull_disabled, unshaded;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform float cloud_coverage = 0.42;
uniform float cloud_cover_softness = 0.0;
uniform float cloud_scale = 1536.0;
uniform float cloud_speed = 16.0;
uniform vec2 cloud_direction = vec2(0.943858, 0.330350);
uniform float cloud_altitude = 3570.57904;
uniform float cloud_period = 32768.0;
uniform float cloud_frame_time = -1.0;

#include "res://core/rendering/cloud_motion.gdshaderinc"

void vertex() {
	if (INSTANCE_CUSTOM.w > cloud_coverage + cloud_cover_softness * 0.5 || cloud_coverage <= 0.0) {
		VERTEX = vec3(0.0); // Degenerate triangles cast nothing; no alpha noise.
	} else {
		float clock = environmental_animation ? (animation_time < 0.0 ? (cloud_frame_time < 0.0 ? TIME : cloud_frame_time) : animation_time) : 0.0;
		// A periodic field lets clouds cross its bounds seamlessly. Adjacent
		// field instances share the same geometry and wind, including offscreen.
		float phase = INSTANCE_CUSTOM.z * TAU;
		float flow = cloud_speed * clock;
		float pace = 0.96 + fract(INSTANCE_CUSTOM.z * 7.31) * 0.08;
		vec2 across = vec2(-cloud_direction.y, cloud_direction.x);
		float meander = (sin(flow * TAU / (cloud_scale * 4.375) + phase) - sin(phase)) * (cloud_scale * 0.0520833);
		vec2 moved = mod(INSTANCE_CUSTOM.xy + cloud_direction * flow * pace + across * meander, vec2(cloud_period));
		vec2 offset = moved - INSTANCE_CUSTOM.xy;
		// One shared pose and a continuous low-frequency warp keep the joined
		// surface coherent through condensation and shear.
		vec3 center = CUSTOM0.xyz;
		vec3 body = cloud_contour_warp(VERTEX - center,clock,cloud_scale,cloud_speed,INSTANCE_CUSTOM.z);
		float detail = fract(INSTANCE_CUSTOM.z * 19.73 + CUSTOM0.w * 7.13);
		float body_phase = CUSTOM0.w * TAU + phase;
		float evolution = flow * TAU / (cloud_scale * 1.125);
		float growth = 0.87 + detail * 0.24 + sin(evolution + body_phase) * 0.075;
		body.xz *= vec2(growth, growth * (0.88 + detail * 0.22));
		body.y *= 0.90 + detail * 0.20;
		center.x += (detail - 0.5) * 0.09;
		center.z += (fract(detail * 5.31) - 0.5) * 0.09;
		center.z += sin(evolution * 0.5 + body_phase) * 0.025;
		VERTEX = center + body;
		// A whole-body aspect ratio varies the silhouette without adding roots,
		// noisy contour vertices or independently bobbing outline fragments.
		VERTEX.xz *= vec2(0.78 + fract(INSTANCE_CUSTOM.z * 13.71) * 0.58,
			0.80 + fract(INSTANCE_CUSTOM.z * 29.23) * 0.40);
		VERTEX.x += VERTEX.z * sin(flow * TAU / (cloud_scale * 4.0) + phase) * 0.08;
		VERTEX *= cloud_scale / 96.0;
		float heading = dot(cloud_direction, cloud_direction) > 0.001 ? atan(cloud_direction.y, cloud_direction.x) : 0.0;
		float angle = heading + (INSTANCE_CUSTOM.z - 0.5) * 0.55;
		VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
		VERTEX.x += offset.x / length(MODEL_MATRIX[0].xyz);
		VERTEX.z += offset.y * 1.2207745888 / length(MODEL_MATRIX[2].xyz);
		VERTEX.y += cloud_altitude / length(MODEL_MATRIX[1].xyz);
	}
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cloud_path_height = cloud_mask_height(point, cloud_altitude, cloud_scale, INSTANCE_CUSTOM.w);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(cloud_ground_projection(point), 1.0);
}

void fragment() {
	ALBEDO = cloud_mask_colour(cloud_path_height, FRONT_FACING);
	ALPHA = 1.0;
}
