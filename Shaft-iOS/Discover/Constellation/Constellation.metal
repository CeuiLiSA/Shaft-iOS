// ConstellationBackdropShader.kt AGSL, Pixiv-Shaft classic 50b5d8c70.
#include <metal_stdlib>
using namespace metal;

namespace shaftStars {
float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm2(float2 p) {
    float v = 0.62 * noise(p);
    p = float2(p.x * 1.62 - p.y * 1.18, p.x * 1.18 + p.y * 1.62) + float2(37.0, 17.0);
    v += 0.38 * noise(p);
    return v;
}

float fbm3(float2 p) {
    float v = 0.0;
    float amp = 0.52;
    float2 shift = float2(37.0, 17.0);
    for (int i = 0; i < 3; i++) {
        v += amp * noise(p);
        p = float2(p.x * 1.62 - p.y * 1.18, p.x * 1.18 + p.y * 1.62) + shift;
        amp *= 0.5;
    }
    return v;
}

} // namespace shaftStars

static half4 constellationSky(float2 fragCoord, float2 uResolution,
                                        float uTime, float2 uCamera, float uZoom,
                                        half4 primary, half4 secondary, float uFusion, float uWarp) {
    using namespace shaftStars;
    float3 uPrimary = float3(primary.rgb);
    float3 uSecondary = float3(secondary.rgb);
    float minDim = max(min(uResolution.x, uResolution.y), 1.0);
    float2 uv = (fragCoord - 0.5 * uResolution) / minDim;
    float2 worldUv = uv / mix(0.85, 1.15, clamp((uZoom - 0.45) / 1.75, 0.0, 1.0)) + uCamera;

    float t = uTime * 0.088;
    // 2-octave warp keeps smooth fluid advection at 33% lower ALU cost
    float2 warp = float2(
        fbm2(worldUv * 1.70 + float2(t, -t * 0.6)),
        fbm2(worldUv * 1.70 + float2(-t * 0.7, t * 0.9) + float2(5.2, 1.3))
    );
    float nebulaA = fbm3(worldUv * 2.10 + warp * 1.18 + float2(t * 0.42, 0.0));
    float nebulaB = fbm2(worldUv * 2.65 - warp * 0.95 + float2(0.0, -t * 0.36));

    // Deep velvet midnight cosmic sky (Genshin Teyvat / WuWa Astral Sea palette)
    float3 baseVoid = float3(0.015, 0.022, 0.056);
    float3 deepIndigo = float3(0.042, 0.068, 0.168);
    float3 auroraCyan = float3(0.18, 0.74, 0.98);
    float3 wishGold = float3(0.99, 0.85, 0.42);
    float3 astralViolet = float3(0.58, 0.32, 0.95);

    float r = length(uv);
    float angle = atan2(uv.y, uv.x);

    // Sweeping diagonal Milky Way ribbon & dual chromatic aurora curtains
    float2 rotUv = float2(worldUv.x * 0.86 - worldUv.y * 0.50, worldUv.x * 0.50 + worldUv.y * 0.86);
    float bandDist = abs(rotUv.y + (warp.x - 0.5) * 0.40);
    float milkyWay = exp(-bandDist * bandDist * 7.8) * smoothstep(0.22, 0.86, nebulaA);
    float auroraRibbon = exp(-abs(rotUv.y - 0.17 + (warp.y - 0.5) * 0.32) * 6.5) * smoothstep(0.34, 0.88, nebulaB);
    float roseRibbon = exp(-abs(rotUv.y + 0.21 + (warp.x - 0.5) * 0.28) * 7.5) * smoothstep(0.38, 0.90, nebulaA * nebulaB * 1.6);

    // Dual counter-rotating Genshin volumetric starlight god-rays (algebraic powers avoid pow() ALU stall)
    float rayA = 0.5 + 0.5 * cos(angle * 6.0 + uTime * 0.28 + warp.x * 1.25);
    float rayA2 = rayA * rayA;
    float rayA5 = rayA2 * rayA2 * rayA;
    float rayB = 0.5 + 0.5 * cos(angle * 8.0 - uTime * 0.20 + warp.y * 1.10);
    float rayB2 = rayB * rayB;
    float rayB6 = rayB2 * rayB2 * rayB2;
    float godRaysA = rayA5 * exp(-r * 1.95) * (0.18 + uFusion * 0.28 + uWarp * 0.36);
    float godRaysB = rayB6 * exp(-r * 2.25) * (0.11 + uFusion * 0.18 + uWarp * 0.24);

    // Wuthering Waves concentric harmonic resonance ripples
    float rip = 0.5 + 0.5 * sin(r * 24.0 - uTime * 2.6);
    float rip2 = rip * rip;
    float wuwaRipple = (rip2 * rip2 * rip2) * exp(-r * 2.65) * (0.075 + uFusion * 0.18 + uWarp * 0.18);

    float coreWell = exp(-r * r * (2.35 - uFusion * 0.65 - uWarp * 0.5));
    float rimDust = smoothstep(0.26, 0.84, nebulaA) * exp(-r * 1.0);
    float filament = smoothstep(0.42, 0.88, nebulaB) * (0.48 + 0.52 * coreWell);

    float3 col = mix(baseVoid, deepIndigo, clamp(nebulaA * 0.94 + coreWell * 0.54, 0.0, 1.0));
    col += mix(uPrimary, auroraCyan, 0.45) * (coreWell * 0.30 + rimDust * 0.26 + milkyWay * 0.30);
    col += mix(uSecondary, astralViolet, 0.45) * (filament * (0.24 + uFusion * 0.30) + auroraRibbon * 0.28);
    col += float3(0.96, 0.48, 0.74) * (roseRibbon * 0.22);
    col += mix(auroraCyan, wishGold, 0.50 + uFusion * 0.48) * godRaysA;
    col += mix(astralViolet, float3(0.85, 0.95, 1.0), 0.55) * godRaysB;
    col += mix(auroraCyan, wishGold, uFusion) * wuwaRipple;

    // Optical gravitational caustic ring + 5-star wish fusion gold bloom
    float ringDist = abs(r - (0.31 + 0.02 * sin(uTime * 0.72)));
    float caustic = exp(-ringDist * 20.0) * (0.085 + uFusion * 0.14 + uWarp * 0.16);
    col += mix(uPrimary, float3(0.88, 0.96, 1.0), 0.58) * caustic;
    col += wishGold * (exp(-r * r * 3.8) * (uFusion * 0.38 + uWarp * 0.32));

    // Gentle vignette keeps floating liquid-glass HUD crisp
    float vig = 1.0 - smoothstep(0.60, 1.38, r) * 0.42;
    col *= vig;

    return half4(half3(clamp(col, 0.0, 1.0)), half(1.0));
}

// The sky is smooth at point resolution. Render it separately so that moving
// a planet doesn't re-evaluate the noise field for every pixel on the display.
struct StarUniforms {
    float4 viewport; // width, height (points), time, zoom
    float4 movement; // camera, charge, glide
    float4 primary, secondary;
};

vertex float4 shaftSkyVertex(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3.0 : -1.0, id == 2 ? -3.0 : 1.0, 0, 1);
}

fragment half4 shaftSkyFragment(float4 pos [[position]], constant StarUniforms &s [[buffer(0)]]) {
    return constellationSky(pos.xy, s.viewport.xy, s.viewport.z, s.movement.xy, s.viewport.w,
                            half4(s.primary), half4(s.secondary), s.movement.z, s.movement.w);
}

// Layout matches StarSprite in ConstellationCanvas.swift. All primitives are
// premultiplied and submitted in painter's order in one instanced pass.
struct StarSprite { float4 rect, color, fx, extra; };
struct StarPoint {
    float4 position [[position]];
    float2 uv;
    float4 color [[flat]];
    float4 fx [[flat]];
    float4 extra [[flat]];
};

vertex StarPoint shaftStarVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                 constant StarUniforms &s [[buffer(0)]],
                                 device const StarSprite *sprites [[buffer(1)]]) {
    StarSprite item = sprites[iid];
    float2 uv, p;
    if (item.fx.x == 3) {
        // A quadratic ribbon. The CPU supplies the anchors just once.
        float t = float(vid / 2) / 12.0;
        float2 a = mix(item.rect.xy, item.extra.xy, t);
        float2 b = mix(item.extra.xy, item.rect.zw, t);
        float2 delta = b - a;
        float2 n = float2(-delta.y, delta.x) * rsqrt(max(dot(delta, delta), 0.0001));
        uv = float2(t, (vid & 1) ? 1.0 : -1.0);
        p = mix(a, b, t) + n * uv.y * (item.fx.y + 0.45);
    } else {
        uint corner = min(vid, 3u);
        uv = float2((corner & 1) ? 1.0 : -1.0, (corner & 2) ? 1.0 : -1.0);
        p = item.rect.xy + item.rect.zw * uv;
    }
    StarPoint out;
    out.position = float4((p / s.viewport.xy * 2 - 1) * float2(1, -1), 0, 1);
    out.uv = uv;
    out.color = item.color;
    out.fx = item.fx;
    out.extra = item.extra;
    return out;
}

fragment half4 shaftStarFragment(StarPoint in [[stage_in]],
                                 texture2d<half> sky [[texture(0)]],
                                 texture2d_array<half> photos [[texture(1)]],
                                 texture2d_array<half> labels [[texture(2)]]) {
    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    int kind = int(in.fx.x);
    float2 uv = in.uv;
    if (kind == 0) return sky.sample(linearSampler, uv * 0.5 + 0.5);
    if (kind == 6) {
        return labels.sample(linearSampler, (uv * 0.5 + 0.5) * in.extra.xy, uint(in.fx.y));
    }
    float d = length(uv);
    float alpha = in.color.a;
    if (kind == 1) alpha *= saturate(1 - d);
    if (kind == 2) alpha *= 1 - smoothstep(0.62, 1.0, d);
    if (kind == 3) {
        alpha *= 1 - smoothstep(in.fx.y - 0.35, in.fx.y + 0.42, abs(uv.y) * (in.fx.y + 0.45));
        if (in.fx.z > 0) alpha *= 1 - smoothstep(0.40, 0.50, fract(uv.x * in.fx.z));
        if (in.fx.w > 0) alpha *= uv.x;
    }
    if (kind == 4) {
        float distanceToLine = abs((d - 1) * in.fx.y + 1.5);
        if (distanceToLine > 2.0) return 0;
        alpha *= 1 - smoothstep(in.fx.z - 0.35, in.fx.z + 0.42, distanceToLine);
        float phase = atan2(uv.y, uv.x) * 0.15915494;
        if (in.extra.x > 0 && fract(phase * in.extra.x) > 0.45) alpha *= 0.12;
        if (in.fx.w >= 0 && fract(phase - in.fx.w) < 0.1) alpha *= 2.5;
    }
    if (kind == 5) {
        float r = in.fx.y;
        float dist = d * (r + 10);
        float rim = dist - r;
        float3 accent = in.color.rgb;
        float fog = in.fx.w;
        float3 rgb = accent;
        alpha = 0;
        if (rim < 0.8) {
            float2 q = uv * ((r + 10) / max(0.1, r));
            float3 dark = float3(0.035, 0.051, 0.145);
            rgb = mix(accent, dark, saturate(length(q) / 1.3));
            if (in.fx.z >= 0) {
                half4 pic = photos.sample(linearSampler, q * 0.5 + 0.5, uint(in.fx.z));
                rgb = mix(rgb, float3(pic.rgb), 1 - fog * 0.72);
            }
            rgb = mix(rgb, float3(0.655, 0.545, 0.98), fog * 0.34);
            float2 v = abs(q);
            float diamond = max(v.x, v.y) + 3.6 * min(v.x, v.y);
            float sigil = (1 - smoothstep(0.56, 0.66, diamond)) * (in.fx.z >= 0 ? fog : 1.0);
            rgb = mix(rgb, in.extra.y > 0 ? float3(1, 0.82, 0.25) : float3(1), sigil);
            rgb = mix(rgb, accent, smoothstep(-in.color.a - 0.4, -in.color.a + 0.4, rim));
            alpha = 1 - smoothstep(0.0, 0.75, rim);
        } else if (in.extra.x > 0) {
            alpha = 0.65 * (1 - smoothstep(0.12, 0.8, abs(rim - 4)));
            if (abs(rim - 8) < 1.4 && fract((atan2(uv.y, uv.x) - in.extra.z) * 0.63662) < 0.396) {
                alpha = 1 - smoothstep(0.45, 1.2, abs(rim - 8));
            }
        }
        return half4(half3(rgb * alpha), half(alpha));
    }
    return half4(half3(in.color.rgb * alpha), half(alpha));
}
