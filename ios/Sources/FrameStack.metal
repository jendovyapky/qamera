#include <metal_stdlib>
using namespace metal;

/* Dlouhá expozice v appce (FrameStack.swift): každý snímek z kamery v Apple Logu → lineární světlo Rec.709 → součet (průměr),
   maximum (světelné stopy), součet čtverců a první snímek (hedvábí). Ve float32, takže ani stovky snímků se nepruhují. */
struct QStackP { uint w; uint h; uint first; uint flags; };

static inline float qAlog(float p) {
    const float r0 = -0.05641088, rt = 0.01, c = 47.28711236, b = 0.00964052, g = 0.08550479, be = 0.69336945;
    const float pt = c * (rt - r0) * (rt - r0);
    if (p >= pt) return exp2((p - be) / g) - b;
    if (p >= 0.0) return sqrt(p / c) + r0;
    return r0;
}

kernel void qstack(device const half4 *src [[buffer(0)]], device float4 *sum [[buffer(1)]], device half4 *mx [[buffer(2)]],
                   device float4 *sq [[buffer(3)]], device half4 *fst [[buffer(4)]], constant QStackP &P [[buffer(5)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= P.w || gid.y >= P.h) return;
    uint i = gid.y * P.w + gid.x;
    float4 s = float4(src[i]);
    float r0 = qAlog(s.r), g0 = qAlog(s.g), b0 = qAlog(s.b);
    float3 l = float3(1.6605 * r0 - 0.5876 * g0 - 0.0728 * b0,
                      -0.1246 * r0 + 1.1329 * g0 - 0.0083 * b0,
                      -0.0182 * r0 - 0.1006 * g0 + 1.1187 * b0);
    // záporné složky = barvy mimo Rec.709 (LED, neon), nechat – RawDevelop je uloží do Display P3
    bool useMx = (P.flags & 1u) != 0u, useSq = (P.flags & 2u) != 0u;
    if (P.first != 0u) {
        sum[i] = float4(l, 1.0);
        if (useMx) mx[i] = half4(float4(min(l, float3(60000.0)), 1.0));
        if (useSq) { sq[i] = float4(l * l, 1.0); fst[i] = half4(float4(min(l, float3(60000.0)), 1.0)); }
        return;
    }
    sum[i] = sum[i] + float4(l, 0.0);
    if (useMx) mx[i] = half4(float4(min(max(float3(mx[i].rgb), l), float3(60000.0)), 1.0));
    if (useSq) sq[i] = sq[i] + float4(l * l, 0.0);
}
