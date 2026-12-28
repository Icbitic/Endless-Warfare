// Shared by the ordinary vertex path and the exact GPU receiving cache.
float object_shadow_exit(vec3 point, vec3 direction) {
	float distance = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= object_lobe_count) { break; }
		vec3 radius = object_lobe_radii[i].xyz + vec3(object_shadow_probe_padding);
		vec3 relative = (point - object_lobes[i].xyz) / radius;
		vec3 ray = direction / radius;
		float a = dot(ray, ray);
		float b = dot(relative, ray);
		float c = dot(relative, relative) - 1.0;
		float discriminant = b * b - a * c;
		if (discriminant >= 0.0) {
			distance = max(distance, (-b + sqrt(discriminant)) / a);
		}
	}
	return distance;
}

float lightloom_sample_exposure(vec3 point, vec3 direction, float pixel_scale) {
	// Use the actual, unpadded volumes. The padded self-exit probe is only
	// for avoiding the owner's shadow-map entry, not for classifying its face.
	vec3 origin = point + direction * (0.05 * pixel_scale);
	float thickness = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= object_lobe_count) { break; }
		vec3 radius = object_lobe_radii[i].xyz;
		vec3 relative = (origin - object_lobes[i].xyz) / radius;
		vec3 ray = direction / radius;
		float a = dot(ray, ray);
		float b = dot(relative, ray);
		float discriminant = b * b - a * (dot(relative, relative) - 1.0);
		if (discriminant <= 0.0) { continue; }
		float extent = sqrt(discriminant);
		float near = max(0.0, (-b - extent) / a);
		float far = (-b + extent) / a;
		thickness = max(thickness, far - near);
	}
	return 1.0 - smoothstep(0.0, pixel_scale, thickness);
}

float lightloom_footprint_exposure(ivec2 pixel, vec3 direction, float pixel_scale) {
	vec4 center = lightloom_receiver(pixel);
	if (!lightloom_coherent_shadows) {
		return lightloom_sample_exposure(center.xyz, direction, pixel_scale);
	}
	float exposure = 0.0;
	float total = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 sample_pixel = pixel + ivec2(x, y);
			if (any(lessThan(sample_pixel, ivec2(0))) || any(greaterThanEqual(sample_pixel, lightloom_native_size))) { continue; }
			vec4 sample_point = lightloom_receiver(sample_pixel);
			if (sample_point.w < 0.5 || abs(sample_point.w - center.w) > 0.5) { continue; }
			float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
			exposure += weight * lightloom_sample_exposure(sample_point.xyz, direction, pixel_scale);
			total += weight;
		}
	}
	return total > 0.0 ? exposure / total : 0.0;
}

float lightloom_neighbour_distance(vec3 point, vec3 camera_direction, int start, int count, float pixel_scale) {
	// Leave the connected set of neighbour volumes containing this point.
	// The ray is toward the camera, so the resolved point projects to the
	// same native pixel. A detached occluder farther along the ray is retained.
	float distance = 0.0;
	float padding = 0.05 * pixel_scale;
	for (int pass = 0; pass < count; pass++) {
		float next_distance = distance;
		for (int i = 0; i < count; i++) {
			int cursor = start + i * 3;
			vec4 x = canopy_neighbour_row(cursor);
			vec4 y = canopy_neighbour_row(cursor + 1);
			vec4 z = canopy_neighbour_row(cursor + 2);
			vec4 origin = vec4(point, 1.0);
			vec3 p = vec3(dot(x, origin), dot(y, origin), dot(z, origin));
			vec3 d = vec3(dot(x.xyz, camera_direction), dot(y.xyz, camera_direction), dot(z.xyz, camera_direction));
			float a = dot(d, d);
			float b = dot(p, d);
			float c = dot(p, p) - 1.0;
			float discriminant = b * b - a * c;
			if (discriminant <= 0.0) { continue; }
			float extent = sqrt(discriminant);
			float near = (-b - extent) / a;
			float far = (-b + extent) / a;
			if (near <= distance && far > distance) {
				next_distance = max(next_distance, far + padding);
			}
		}
		if (next_distance <= distance) { break; }
		distance = next_distance;
	}
	return distance;
}

vec3 lightloom_neighbour_receiver(vec3 point, vec3 camera_direction, int start, int count, float pixel_scale) {
	return point + camera_direction * lightloom_neighbour_distance(point, camera_direction, start, count, pixel_scale);
}

vec4 lightloom_resolved_neighbour_footprint(ivec2 pixel, vec3 direction, vec3 camera_direction,
		int start, int count, float pixel_scale) {
	vec4 center = lightloom_receiver(pixel);
	vec3 correction = vec3(0.0);
	float visibility = 0.0;
	float total = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 sample_pixel = pixel + ivec2(x, y);
			if (any(lessThan(sample_pixel, ivec2(0))) || any(greaterThanEqual(sample_pixel, lightloom_native_size))) { continue; }
			vec4 sample_point = lightloom_receiver(sample_pixel);
			if (sample_point.w < 0.5 || abs(sample_point.w - center.w) > 0.5) { continue; }
			float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
			vec3 point = lightloom_neighbour_receiver(sample_point.xyz, camera_direction, start, count, pixel_scale);
			float distance = object_shadow_exit(point, direction) + 1.5 * pixel_scale;
			float exposure = lightloom_exposed_receivers ? lightloom_sample_exposure(sample_point.xyz, direction, pixel_scale) : 1.0;
			visibility += weight * mix(1.0, canopy_segment_visibility(point, direction, distance, start, count, pixel_scale), exposure);
			correction += weight * (point - sample_point.xyz);
			total += weight;
		}
	}
	return total > 0.0 ? vec4(correction / total, visibility / total) : vec4(0.0, 0.0, 0.0, 1.0);
}

float lightloom_neighbour_visibility(ivec2 pixel, vec3 direction, int start, int count, float pixel_scale) {
	vec4 center = lightloom_receiver(pixel);
	float visibility = 0.0;
	float total = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 sample_pixel = pixel + ivec2(x, y);
			if (any(lessThan(sample_pixel, ivec2(0))) || any(greaterThanEqual(sample_pixel, lightloom_native_size))) { continue; }
			vec4 sample_point = lightloom_receiver(sample_pixel);
			// Transparent pixels and the crown/trunk material boundary are
			// excluded. Never soften source paint or bleed across the silhouette.
			if (sample_point.w < 0.5 || abs(sample_point.w - center.w) > 0.5) { continue; }
			float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
			float distance = object_shadow_exit(sample_point.xyz, direction) + 1.5 * pixel_scale;
			float exposure = lightloom_exposed_receivers ? lightloom_sample_exposure(sample_point.xyz, direction, pixel_scale) : 1.0;
			visibility += weight * mix(1.0, canopy_segment_visibility(sample_point.xyz, direction, distance, start, count, pixel_scale), exposure);
			total += weight;
		}
	}
	return total > 0.0 ? visibility / total : 1.0;
}
