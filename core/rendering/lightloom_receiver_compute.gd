extends RefCounted

# Compiled on the main RenderingDevice; shared trace functions are inserted
# from ShaderInclude resources, which remain available in exported games.
const SOURCE = """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, std430) readonly buffer Instances { vec4 instances[]; };
layout(set = 0, binding = 1, std430) readonly buffer Shapes { vec4 shapes[]; };
layout(set = 0, binding = 2) uniform sampler2D receiver_atlas;
layout(set = 0, binding = 3) uniform sampler2D centroid_atlas;
layout(set = 0, binding = 4) uniform sampler2D canopy_neighbour_field;
layout(set = 0, binding = 5, rg32f) uniform image2D output_probes;
layout(set = 0, binding = 6, rg16) uniform writeonly image2D output_visibility;
layout(set = 0, binding = 7, r32f) uniform image2D ray_field;
layout(set = 1, binding = 0, std430) buffer Footprint { float visibility_samples[]; };
layout(set = 0, binding = 8, rg32f) uniform image2D sun_fields;
layout(push_constant, std430) uniform Params { vec4 sun; vec4 dimensions; } params;

ivec2 lightloom_native_size;
int object_lobe_count;
float object_shadow_probe_padding;
vec4 object_lobes[8];
vec4 object_lobe_radii[8];
ivec2 variant_origin;
int instance_base;
bool lightloom_coherent_shadows = true;
bool lightloom_exposed_receivers = true;
vec4 lightloom_receiver(ivec2 pixel) { return texelFetch(receiver_atlas, variant_origin + pixel, 0); }

// Each variant keeps the native silhouette. Its centroid alpha maps an
// opaque pixel to the same packed offset for every root.
int cache_index(ivec2 pixel) {
    return instance_base + int(texelFetch(centroid_atlas, variant_origin + pixel, 0).a) - 1;
}

ivec2 cache_address(ivec2 pixel) {
    int width = int(params.dimensions.x);
    int index = cache_index(pixel);
    return ivec2(index % width, index / width);
}

// TRACE_FUNCTIONS
// RECEIVING_FUNCTIONS

// All corrections point straight toward the camera. Keep the signed distance
// from the shared painted centroid, so one texel holds both ray distances.
float centroid_travel(ivec2 pixel, vec3 center_point, vec3 camera_direction, int start, int count) {
    if (count == 0) { return 0.0; }
    vec4 center = lightloom_receiver(pixel);
    float correction = 0.0;
    float total = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            ivec2 sample_pixel = pixel + ivec2(x, y);
            if (any(lessThan(sample_pixel, ivec2(0))) || any(greaterThanEqual(sample_pixel, lightloom_native_size))) { continue; }
            vec4 sample_point = lightloom_receiver(sample_pixel);
            if (sample_point.w < 0.5 || abs(sample_point.w - center.w) > 0.5) { continue; }
            float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
            float travel = imageLoad(ray_field, cache_address(sample_pixel)).r;
            correction += weight * travel;
            total += weight;
        }
    }
    float shift = total > 0.0 ? correction / total : 0.0;
    return shift + lightloom_neighbour_distance(center_point + camera_direction * shift,
        camera_direction, start, count, params.sun.w);
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    int slot = int(gl_GlobalInvocationID.z);
    if (slot >= int(params.dimensions.z)) { return; }
    bool variant_pass = int(params.dimensions.w) == 3;
    vec4 instance = variant_pass ? vec4(float(slot), 0.0, 0.0, 0.0) : instances[slot * 2];
    int variant = int(instance.x + 0.5);
    vec4 metadata = shapes[variant * 18];
    lightloom_native_size = ivec2(metadata.xy + vec2(0.5));
    object_lobe_count = int(metadata.z + 0.5);
    object_shadow_probe_padding = metadata.w;
    variant_origin = ivec2(shapes[variant * 18 + 1].xy + vec2(0.5));

    if (any(greaterThanEqual(pixel, lightloom_native_size))) { return; }
    vec4 original = lightloom_receiver(pixel);
    if (original.w < 0.5) { return; }
    instance_base = variant_pass ? 0 : int(instances[slot * 2 + 1].x);
    ivec2 address = variant_pass ? variant_origin + pixel : cache_address(pixel);
    int start = int(instance.y + 0.5);
    int count = int(instance.z + 0.5);
    vec3 camera_direction = vec3(0.0, 0.8191520443, 0.5735764364) / params.sun.w;
    // Camera-side overlap resolution depends only on static root geometry.
    // Every resolution moves along the same camera ray. The painted pixel
    // supplies its origin, so store only its travel distance.
    if (params.dimensions.w < 0.5) {
        float travel = count > 0 ? lightloom_neighbour_distance(original.xyz, camera_direction, start, count, params.sun.w) : 0.0;
        imageStore(ray_field, address, vec4(travel, 1.0, 0.0, 0.0));
        return;
    }
    if (params.dimensions.w < 1.5) {
        vec3 center_point = texelFetch(centroid_atlas, variant_origin + pixel, 0).xyz;
        imageStore(output_probes, address, vec4(centroid_travel(pixel, center_point, camera_direction, start, count), 0.0, 1.0, 1.0));
        return;
    }
    if (params.dimensions.w > 3.5) {
        // The nine footprint samples are shared by adjacent native pixels.
        // Filter their once-computed ray results, keeping the exact original
        // material/alpha boundaries and weights.
        float visibility = 1.0;
        if (count > 0) {
            float total = 0.0;
            float covered = 0.0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    ivec2 sample_pixel = pixel + ivec2(x, y);
                    if (any(lessThan(sample_pixel, ivec2(0))) || any(greaterThanEqual(sample_pixel, lightloom_native_size))) { continue; }
                    vec4 sample_point = lightloom_receiver(sample_pixel);
                    if (sample_point.w < 0.5 || abs(sample_point.w - original.w) > 0.5) { continue; }
                    float weight = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
                    covered += weight * visibility_samples[cache_index(sample_pixel)];
                    total += weight;
                }
            }
            visibility = total > 0.0 ? covered / total : 1.0;
        }
        imageStore(output_visibility, address, vec4(imageLoad(sun_fields, variant_origin + pixel).g, visibility, 0.0, 1.0));
        return;
    }
    for (int i = 0; i < 8; i++) {
        object_lobes[i] = shapes[variant * 18 + 2 + i * 2];
        object_lobe_radii[i] = shapes[variant * 18 + 3 + i * 2];
    }
    vec3 direction = normalize(params.sun.xyz) / params.sun.w;
    if (variant_pass) {
        // Exposure belongs to the source surface, shared by every root of
        // this variant. It is independent of neighbour overlap resolution.
        imageStore(sun_fields, address, vec4(lightloom_sample_exposure(original.xyz, direction, params.sun.w),
            lightloom_footprint_exposure(pixel, direction, params.sun.w), 0.0, 1.0));
        return;
    }
    float shift = imageLoad(output_probes, address).x;
    vec3 point = texelFetch(centroid_atlas, variant_origin + pixel, 0).xyz + camera_direction * shift;
    float travel = imageLoad(ray_field, address).r;
    vec3 receiver_point = original.xyz + camera_direction * travel;
    float visibility = 1.0;
    if (count > 0) {
        float exposure = imageLoad(sun_fields, variant_origin + pixel).r;
        // mix(..., exposure) cannot short-circuit the ray query. Most crown
        // undersides have exactly zero exposure and need no neighbour test.
        if (exposure > 0.0) {
            float skip = object_shadow_exit(receiver_point, direction) + 1.5 * params.sun.w;
            visibility = mix(1.0, canopy_segment_visibility(receiver_point, direction, skip, start, count, params.sun.w), exposure);
        }
    }
    float exit_distance = object_shadow_exit(point, direction) + 1.5 * params.sun.w;
    imageStore(output_probes, address, vec4(shift, exit_distance, 1.0, 1.0));
    visibility_samples[cache_index(pixel)] = visibility;
}
"""
