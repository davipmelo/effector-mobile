// Camera calibration (Lightroom-style primaries). u: 0..8 3×3 matrix (row-major, linear sRGB,
// white-preserving), 9 shadow tint (-1 green … +1 magenta)
layout(set = 0, binding = 7) uniform texture2D a;
void main() {
    uvec2 gid = gl_GlobalInvocationID.xy;
    if (gid.x >= uint(imageSize(o).x) || gid.y >= uint(imageSize(o).y)) return;
    vec4 src = texelFetch(sampler2D(a, sNear), ivec2(gid), 0);
    vec3 l = toLinear(clamp(src.rgb, 0.0, 1.0));
    mat3 m = mat3(u[0], u[3], u[6], u[1], u[4], u[7], u[2], u[5], u[8]);
    vec3 c = max(m * l, vec3(0.0));
    float t = u[9];
    if (t != 0.0) {
        float y = dot(c, vec3(0.2126, 0.7152, 0.0722));
        float w = pow(clamp(1.0 - toSRGB(vec3(y)).x, 0.0, 1.0), 2.5);
        c *= vec3(1.0 + 0.12 * t * w, 1.0 - 0.12 * t * w, 1.0 + 0.12 * t * w);
    }
    imageStore(o, ivec2(gid), vec4(clamp(toSRGB(max(c, vec3(0.0))), 0.0, 1.0), src.a));
}
