vec4 canopy_neighbour_row(int index) {
	// CanopyNeighbours.WIDTH. All non-empty fields share this stride.
	const int width = 1024;
	return texelFetch(canopy_neighbour_field, ivec2(index % width, index / width), 0);
}

float canopy_segment_visibility(vec3 point, vec3 direction, float length, int start, int count, float pixel_scale) {
	float occlusion = 0.0;
	for (int i = 0; i < count; i++) {
		int cursor = start + i * 3;
		vec4 x = canopy_neighbour_row(cursor);
		vec4 y = canopy_neighbour_row(cursor + 1);
		vec4 z = canopy_neighbour_row(cursor + 2);
		vec4 origin = vec4(point, 1.0);
		vec3 p = vec3(dot(x, origin), dot(y, origin), dot(z, origin));
		vec3 d = vec3(dot(x.xyz, direction), dot(y.xyz, direction), dot(z.xyz, direction));
		float a = dot(d, d);
		float b = dot(p, d);
		float c = dot(p, p) - 1.0;
		float discriminant = b * b - a * c;
		if (discriminant <= 0.0) { continue; }
		float extent = sqrt(discriminant);
		float near = max(0.0, (-b - extent) / a);
		float far = min(length, (-b + extent) / a);
		// Resolve at the native texel centre. A one-pixel thickness transition
		// avoids a new noisy binary threshold at a grazing branch boundary.
		occlusion = max(occlusion, smoothstep(0.0, pixel_scale, far - near));
		if (occlusion >= 0.999) { break; }
	}
	return 1.0 - occlusion;
}
