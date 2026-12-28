// Map casters and the corresponding receiving probes through the same
// light-space transform. The visible raster and physical normals stay put.
uniform mat4 shadow_grid = mat4(1.0);

vec3 shadow_probe(vec3 point, mat4 view, mat4 inverse_view) {
	return (view * (shadow_grid * (inverse_view * vec4(point, 1.0)))).xyz;
}

// Sun slope in XZ, clip units per ground unit and per shadow texel.
uniform vec4 ground_ray = vec4(0.0);

vec4 shadow_position(vec4 world, mat4 view, mat4 projection) {
	mat4 light = projection * view * shadow_grid;
	vec4 clip = light * world;
	if (ground_ray.w > 0.0) {
		// The light camera translates by whole texels. Evaluate each ray's
		// ground intersection independently of camera depth. Keep the
		// original Z for occlusion on raised surfaces.
		vec2 origin = round(light[3].xy / ground_ray.w) * ground_ray.w;
		vec2 foot = world.xz - world.y * ground_ray.xy;
		vec2 axes = sign(vec2(projection[0][0], projection[1][1]));
		clip.xy = origin + foot * vec2(1.0, -0.8191520443) * axes * ground_ray.z;
	}
	return clip;
}
