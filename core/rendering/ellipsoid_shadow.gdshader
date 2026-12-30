shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled, unshaded, skip_vertex_transform;

// Dedicated to the existing orthographic directional-shadow pass. Visible
// paint and reflection meshes remain the original native-pixel geometry.
// Match the area of the source caster's 12-sided cross-section. The equivalent
// ellipse uses sqrt(sin(TAU / 12) / (TAU / 12)) of its vertex radii.
const float CASTER_RADIUS_SCALE = 0.97720502;
// Light-space half size at ground level and extra reach per unit of
// height. A zero extent leaves the entire shadow atlas available.
uniform vec4 shadow_extent = vec4(0.0);
uniform sampler2D prop_atlas : source_color, filter_nearest, repeat_disable;
varying flat float section;
varying flat vec3 ellipsoid_center;
varying flat vec3 ellipsoid_radii;

void vertex() {
    mat4 caster = MODEL_MATRIX;
    if (CUSTOM1.w > 0.0) {
        caster[0].xyz *= CUSTOM1.w;
        caster[1].xyz *= CUSTOM1.w;
        caster[2].xyz *= CUSTOM1.w;
        caster[3].xyz += CUSTOM1.xyz;
    }
    vec4 world = caster * vec4(VERTEX, 1.0);
    section = CUSTOM0.w;
    if (section > 0.5) {
        POSITION = shadow_position(caster[3], mat3(caster) * VERTEX, VIEW_MATRIX, PROJECTION_MATRIX);
    } else {
        mat4 projected_model = VIEW_MATRIX * shadow_grid * caster;
        ellipsoid_center = (projected_model * vec4(VERTEX,1.0)).xyz;
        ellipsoid_radii = CUSTOM0.xyz * CASTER_RADIUS_SCALE;
        vec2 axis_x = projected_model[0].xy * ellipsoid_radii.x;
        vec2 axis_y = projected_model[1].xy * ellipsoid_radii.y;
        vec2 axis_z = projected_model[2].xy * ellipsoid_radii.z;
        vec2 extent = sqrt(axis_x * axis_x + axis_y * axis_y + axis_z * axis_z);
        // The quad already includes model scale. The depth ray below works in
        // world units, including for trees instanced at their native art scale.
        ellipsoid_radii *= length(caster[0].xyz);
        // No receiver above this ellipsoid can be behind it along a
        // downward ray. Bound its possible receivers before tracing pixels.
        float height = world.y + ellipsoid_radii.y;
        vec2 window = shadow_extent.xy + shadow_extent.zw * max(0.0, height);
        bool outside = shadow_extent.x > 0.0 && any(greaterThan(abs(ellipsoid_center.xy) - extent, window));
        vec2 corner = (UV * 2.0 - 1.0) * extent;
        VERTEX = ellipsoid_center + vec3(corner,0.0);
        vec4 center = shadow_position(world, VIEW_MATRIX, PROJECTION_MATRIX);
        POSITION = outside ? vec4(2.0, 2.0, 2.0, 1.0) : center + PROJECTION_MATRIX * vec4(corner,0.0,0.0);
    }
}

void fragment() {
    if (section > 0.5) {
        if (texelFetch(prop_atlas, ivec2(floor(UV)), 0).a < 0.5) { discard; }
        DEPTH = FRAGCOORD.z;
    } else {
        mat3 from_grid = inverse(mat3(shadow_grid)) * mat3(INV_VIEW_MATRIX);
        vec3 point = from_grid * (VERTEX - ellipsoid_center);
        vec3 ray = -from_grid[2];
        point /= ellipsoid_radii;
        ray /= ellipsoid_radii;
        float a = dot(ray,ray);
        float b = dot(point,ray);
        float discriminant = b * b - a * (dot(point,point) - 1.0);
        if (discriminant <= 0.0) { discard; }
        float near = (-b - sqrt(discriminant)) / a;
        vec4 projected = PROJECTION_MATRIX * vec4(VERTEX + vec3(0.0,0.0,-near),1.0);
        DEPTH = projected.z / projected.w;
    }
}
