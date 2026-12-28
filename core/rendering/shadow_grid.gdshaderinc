// Map casters and the corresponding receiving probes through the same
// light-space transform. The visible raster and physical normals stay put.
uniform mat4 shadow_grid = mat4(1.0);

vec3 shadow_probe(vec3 point, mat4 view, mat4 inverse_view) {
	return (view * (shadow_grid * (inverse_view * vec4(point, 1.0)))).xyz;
}

// Sun slope in XZ, clip units per ground unit and per shadow texel.
uniform vec4 ground_ray = vec4(0.0);

// Project a crown relative to its planted root. Adding the world offset
// to its vertices first can move a grazing edge across a shadow texel
// when the renderer rebases the camera.
vec4 shadow_position(vec4 root, vec3 offset, mat4 view, mat4 projection) {
	vec4 world = root + vec4(offset, 0.0);
	mat4 light = projection * view * shadow_grid;
	vec4 clip = light * world;
	if (ground_ray.w > 0.0) {
		// The light camera translates by whole texels. Evaluate each ray's
		// ground intersection independently of camera depth. Keep the
		// original Z for occlusion on raised surfaces.
		vec2 origin = round(light[3].xy / ground_ray.w) * ground_ray.w;
		vec2 axis = vec2(1.0, -0.8191520443);
		vec2 scale = sign(vec2(projection[0][0], projection[1][1])) * ground_ray.z;
		// Roots are planted on the half-unit art grid. Only undo the
		// ground-scale roundoff at the root, leaving every ray continuous.
		vec2 base = round(root.xz * axis * 2.0) * 0.5;
		vec2 foot = (offset.xz - world.y * ground_ray.xy) * axis;
		clip.xy = (origin + base * scale) + foot * scale;
	}
	return clip;
}

vec4 shadow_position(vec4 world, mat4 view, mat4 projection) {
	return shadow_position(vec4(vec3(0.0), world.w), world.xyz, view, projection);
}
