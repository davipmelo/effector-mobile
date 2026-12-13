// Luminance range mask (0.9.3, Lightroom-style): selects the original photo's tones between
// u[0] (low) and u[1] (high), fading out over u[2] (smoothness, in tone units) on both sides.
// textures: a = the source photo (any size; sampled by position)
layout(set = 0, binding = 7) uniform texture2D a;
void main() {
    uvec2 gid = gl_GlobalInvocationID.xy;
    ivec2 sz = imageSize(o);
    if (gid.x >= uint(sz.x) || gid.y >= uint(sz.y)) return;
    vec2 uv = (vec2(gid) + 0.5) / vec2(sz);
    vec3 c = clamp(textureLod(sampler2D(a, sLin), uv, 0.0).rgb, 0.0, 1.0);
    float l = luma(c);
    float lo = u[0], hi = u[1], s = max(u[2], 1e-4);
    float v = smoothstep(lo - s, lo, l) * (1.0 - smoothstep(hi, hi + s, l));
    // keep the very ends fully selected when the range touches them
    if (lo <= 0.0005 && l <= lo) v = 1.0;
    if (hi >= 0.9995 && l >= hi) v = 1.0;
    imageStore(o, ivec2(gid), vec4(v, v, v, 1.0));
}
