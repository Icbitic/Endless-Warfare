extends RefCounted

const SOURCE = """
#version 450
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0, std430) readonly buffer Roots { vec4 roots[]; };
layout(set = 0, binding = 1, std430) readonly buffer Anchors { vec4 anchors[]; };
layout(set = 0, binding = 2, rgba32f) uniform writeonly image2D poses;
layout(push_constant, std430) uniform Params { vec4 timing; vec4 wind; } params;
const float TAU = 6.28318530718;

vec3 turn(vec3 p, float shear, float scale, vec2 rotation, vec2 aspect) {
    p.xz *= aspect;
    p.x += p.z * shear;
    p *= scale;
    p.xz = mat2(vec2(rotation.x,rotation.y),vec2(-rotation.y,rotation.x)) * p.xz;
    return p;
}

void main() {
    int row = int(gl_GlobalInvocationID.x);
    if (row >= int(params.wind.w)) { return; }
    vec4 instance = roots[row * 2];
    vec4 basis = roots[row * 2 + 1];
    vec4 anchor = anchors[int(basis.w)];
    vec3 center = anchor.xyz;
    float phase = instance.z * TAU;
    float flow = params.timing.z * params.timing.x;
    float scale = params.timing.y;
    vec2 direction = params.wind.xy;
    float pace = 0.96 + fract(instance.z * 7.31) * 0.08;
    vec2 across = vec2(-direction.y,direction.x);
    float meander = (sin(flow * TAU / (scale * 4.375) + phase) - sin(phase)) * (scale * 0.0520833);
    vec2 offset = mod(instance.xy + direction * flow * pace + across * meander, vec2(params.timing.w)) - instance.xy;
    float detail = fract(instance.z * 19.73 + anchor.w * 7.13);
    float body_phase = anchor.w * TAU + phase;
    float evolution = flow * TAU / (scale * 1.125);
    float growth = 0.87 + detail * 0.24 + sin(evolution + body_phase) * 0.075;
    center.x += (detail - 0.5) * 0.09;
    center.z += (fract(detail * 5.31) - 0.5) * 0.09;
    center.z += sin(evolution * 0.5 + body_phase) * 0.025;
    float shear = sin(flow * TAU / (scale * 4.0) + phase) * 0.08;
    float heading = dot(direction,direction) > 0.001 ? atan(direction.y,direction.x) : 0.0;
    float angle = heading + (instance.z - 0.5) * 0.55;
    vec2 rotation = vec2(cos(angle),sin(angle));
    vec2 aspect = vec2(0.78 + fract(instance.z * 13.71) * 0.58,0.80 + fract(instance.z * 29.23) * 0.40);
    vec3 x = turn(vec3(growth,0.0,0.0),shear,scale / 96.0,rotation,aspect);
    vec3 y = turn(vec3(0.0,0.90 + detail * 0.20,0.0),shear,scale / 96.0,rotation,aspect);
    vec3 z = turn(vec3(0.0,0.0,growth * (0.88 + detail * 0.22)),shear,scale / 96.0,rotation,aspect);
    vec3 origin = turn(center,shear,scale / 96.0,rotation,aspect);
    origin += vec3(offset.x / basis.x,params.wind.z / basis.y,offset.y * 1.2207745888 / basis.z);
    imageStore(poses,ivec2(0,row),vec4(x,0.0));
    imageStore(poses,ivec2(1,row),vec4(y,0.0));
    imageStore(poses,ivec2(2,row),vec4(z,0.0));
    imageStore(poses,ivec2(3,row),vec4(origin,1.0));
}
"""
