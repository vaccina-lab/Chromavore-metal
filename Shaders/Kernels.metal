#include <metal_stdlib>
using namespace metal;

// I: engine, cell, palCount, bayerN
// F: strength, scale, swirl, ripple, wave, time, srcW, srcH, outW, outH,
//    zoom, spin, panX, panY, shake, skew, grain
kernel void ditherKernel(texture2d<float, access::sample> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         texture2d<float, access::sample> noise [[texture(2)]],
                         device const float4* pal [[buffer(0)]],
                         device const float* bayer [[buffer(1)]],
                         device const int* I [[buffer(2)]],
                         device const float* F [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]])
{
    int engine = I[0];
    int cell = max(1, I[1]);
    int palCount = I[2];
    int bayerN = I[3];
    float strength = F[0], scale = max(1.0f, F[1]);
    float swirl = F[2], ripple = F[3], wave = F[4], time = F[5];
    float2 srcSize = float2(F[6], F[7]);
    float2 outSize = float2(F[8], F[9]);
    float zoom = F[10], spin = F[11], panX = F[12], panY = F[13], shake = F[14], skew = F[15], grain = F[16];
    if (gid.x >= (uint)outSize.x || gid.y >= (uint)outSize.y) return;

    float2 pos = float2(gid);
    float2 cc = floor(pos / float(cell));
    float2 center = (cc + 0.5) * float(cell);

    // global motion transform (zoom/spin/pan/shake/skew) about center
    float2 c = outSize * 0.5;
    float2 d = (center - c) / c;
    if (shake > 0) {
        float n = fract(sin(dot(floor(time * 8.0) + cc, float2(12.9898, 78.233))) * 43758.5453);
        d += (n - 0.5) * shake * 0.1;
    }
    d /= max(0.05, zoom);
    float ang = spin;
    float ca = cos(ang), sa = sin(ang);
    d = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
    d.x -= d.y * skew;
    d -= float2(panX, panY);
    float r = length(d);
    float a = atan2(d.y, d.x);
    if (swirl > 0) { a += -(1 - min(r, 1.0f)) * swirl * 5 + time * swirl * 1.1; }
    if (ripple > 0) { r += sin(r * 16 - time * 3) * ripple * 0.09; }
    float2 nd = float2(cos(a), sin(a)) * r;
    float2 uv = c + nd * c;
    if (wave > 0) { uv.x += sin(uv.y / outSize.y * 6.283 * (1 + wave) + time) * wave * outSize.x * 0.05; }
    float2 suv = clamp(uv / outSize * srcSize, float2(0), srcSize - 1);
    constexpr sampler s(coord::pixel, filter::nearest, address::clamp_to_edge);
    float3 col = src.sample(s, suv).rgb;

    float t = 0;
    int cx = (int)cc.x, cy = (int)cc.y;
    if (engine == 1) { int n = bayerN; t = (bayer[(cy % n) * n + (cx % n)] + 0.5) / float(n * n) - 0.5; }
    else if (engine == 2) { float per = 4 * scale; float2 q = fmod(center, per) - per / 2; t = length(q) / (per / 2) - 0.5; }
    else if (engine == 3) { t = ((((int)floor(center.x / (3 * scale)) + (int)floor(center.y / (3 * scale))) % 2) == 0) ? -0.35 : 0.35; }
    else if (engine == 4) { t = fmod(center.y, 6 * scale) / (6 * scale) - 0.5; }
    else if (engine == 5) { t = fmod(center.x, 6 * scale) / (6 * scale) - 0.5; }
    else if (engine == 6) { t = fmod(center.x + center.y, 8 * scale) / (8 * scale) - 0.5; }
    else if (engine == 7) { t = ((((int)floor(center.x / (2 * scale)) + (int)floor(center.y / (2 * scale))) % 2) == 0) ? -0.3 : 0.3; }
    else if (engine == 8) { float per = 4 * scale; float2 q = fmod(center, per) - per / 2; t = length(q) / (per / 2) - 0.5; }
    else if (engine == 9) { float2 nq = fmod(center + grain * 7.0, 64.0); t = noise.sample(s, nq).r - 0.5; }

    float amp = strength * (palCount <= 2 ? 0.42 : (palCount <= 4 ? 0.72 : 1.0)) * 0.64;
    float3 adj = col + t * amp;
    float best = 1e9;
    float3 bc = pal[0].rgb;
    for (int i = 0; i < palCount; i++) {
        float3 dd = adj - pal[i].rgb;
        float dist = dot(dd, dd);
        if (dist < best) { best = dist; bc = pal[i].rgb; }
    }
    dst.write(float4(bc, 1), gid);
}

kernel void upscaleKernel(texture2d<float, access::sample> src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    constexpr sampler s(coord::pixel, filter::nearest, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height()) * float2(src.get_width(), src.get_height());
    dst.write(src.sample(s, uv), gid);
}
