shader_type spatial;
render_mode blend_add, depth_test_disabled, depth_draw_never, cull_disabled, unshaded;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform float cloud_coverage = 0.42;
uniform float cloud_cover_softness = 0.0;
uniform float cloud_scale = 1536.0;
uniform float cloud_speed = 16.0;
uniform vec2 cloud_direction = vec2(0.943858,0.330350);
uniform float cloud_altitude = 3570.57904;
uniform float cloud_period = 32768.0;
uniform float cloud_frame_time = -1.0;
uniform sampler2D cloud_poses : filter_nearest, repeat_disable;

#include "res://core/rendering/cloud_motion.gdshaderinc"

void vertex() {
	if (INSTANCE_CUSTOM.w > cloud_coverage + cloud_cover_softness * 0.5 || cloud_coverage <= 0.0) {
		VERTEX = vec3(0.0);
	} else {
		// The draw order can change when offscreen roots are culled.
		int row = int(COLOR.r + 0.5);
		float clock = environmental_animation ? (animation_time < 0.0 ? (cloud_frame_time < 0.0 ? TIME : cloud_frame_time) : animation_time) : 0.0;
		vec3 x = texelFetch(cloud_poses,ivec2(0,row),0).xyz;
		vec3 y = texelFetch(cloud_poses,ivec2(1,row),0).xyz;
		vec3 z = texelFetch(cloud_poses,ivec2(2,row),0).xyz;
		vec3 origin = texelFetch(cloud_poses,ivec2(3,row),0).xyz;
		VERTEX = mat3(x,y,z) * cloud_contour_warp(VERTEX - CUSTOM0.xyz,clock,cloud_scale,cloud_speed,INSTANCE_CUSTOM.z) + origin;
	}
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cloud_path_height = cloud_mask_height(point, cloud_altitude, cloud_scale, INSTANCE_CUSTOM.w);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(cloud_ground_projection(point), 1.0);
}

void fragment() {
	ALBEDO = cloud_mask_colour(cloud_path_height, FRONT_FACING);
	ALPHA = 1.0;
}
