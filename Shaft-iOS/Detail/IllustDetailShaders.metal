// 1:1 Metal port of Pixiv-Shaft `IllustDetailShaders.kt` (AGSL -> MSL) for SwiftUI `.layerEffect`.
//
// MIT + Commons Clause License Condition v1.0 (for `illustDetailMelt` / React Bits MorphSlider)
// Copyright (c) 2026 David Haz — used as part of Shaft-iOS application.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

constant float kPi = 3.14159265359f;

static inline half3 sampleRgb(SwiftUI::Layer content, float2 coord, float2 maxCoord, float3 uBackdrop) {
    float2 c = clamp(coord, float2(0.5f), maxCoord);
    half4 s = content.sample(c);
    return s.rgb + half3(uBackdrop) * (half(1.0h) - s.a);
}

static inline float hash21(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031f);
    p3 += dot(p3, float3(p3.y, p3.z, p3.x) + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0f - 2.0f * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0f, 0.0f));
    float c = hash21(i + float2(0.0f, 1.0f));
    float d = hash21(i + float2(1.0f, 1.0f));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm4(float2 p) {
    float v = 0.0f;
    float a = 0.5f;
    for (int i = 0; i < 4; i++) {
        v += a * valueNoise(p);
        p *= 2.0f;
        a *= 0.5f;
    }
    return v * (1.0f / 0.9375f);
}

// MARK: - 1. MELT (液态溶变)

[[ stitchable ]] half4 illustDetailMelt(
    float2 fragCoord,
    SwiftUI::Layer content,
    float2 uResolution,
    float uProgress,
    float uRole,
    float uPhase,
    float uIntensity,
    float uScale,
    float uAberration,
    float uVignette,
    float3 uOverlay,
    float3 uBackdrop
) {
    const float meltEdge = 0.15f;
    const float sweepBias = 0.15f;

    float p = clamp(uProgress, 0.0f, 1.0f);
    float env = sin(p * kPi);
    float2 safeRes = max(uResolution, float2(1.0f));
    float2 maxCoord = max(safeRes - float2(0.5f), float2(0.5f));
    float2 uv = fragCoord / safeRes;
    float minDim = min(safeRes.x, safeRes.y);
    float2 isoUv = fragCoord / max(minDim, 1.0f);

    float nn = fbm4(isoUv * uScale + uPhase);
    float field = mix(nn, 1.0f - uv.x, sweepBias);
    float pMapped = mix(-meltEdge, 1.0f + meltEdge, p);
    float m = smoothstep(field - meltEdge, field + meltEdge, pMapped);

    if (uRole > 0.5f && m <= 0.0005f) {
        return half4(0.0h);
    }
    if (uRole <= 0.5f && m >= 0.9999f) {
        return half4(half3(uBackdrop), half(1.0h));
    }

    float warp = fbm4(isoUv * (uScale * 1.7f) - uPhase * 0.67f);
    float2 g = float2(nn, warp) - 0.5f;
    float dispFactor = uRole > 0.5f ? -(1.0f - p) : p;
    float2 samplePos = fragCoord + g * (minDim * uIntensity * 0.5f * dispFactor);

    float caPx = uAberration * env * 0.03f * minDim;
    half3 col;
    if (caPx > 0.25f) {
        col = half3(
            sampleRgb(content, samplePos + float2(caPx, 0.0f), maxCoord, uBackdrop).r,
            sampleRgb(content, samplePos, maxCoord, uBackdrop).g,
            sampleRgb(content, samplePos - float2(caPx, 0.0f), maxCoord, uBackdrop).b
        );
    } else {
        col = sampleRgb(content, samplePos, maxCoord, uBackdrop);
    }

    if (uVignette > 0.001f && env > 0.001f) {
        float vig = 1.0f - smoothstep(0.25f, 1.25f, length(uv - 0.5f));
        col = mix(col, half3(uOverlay), half((1.0f - vig) * uVignette * env));
    }

    if (uRole > 0.5f) {
        half hm = half(m);
        return half4(col * hm, hm);
    }
    return half4(col, half(1.0h));
}

// MARK: - 2. PRISM (棱镜折光)

[[ stitchable ]] half4 illustDetailPrism(
    float2 fragCoord,
    SwiftUI::Layer content,
    float2 uResolution,
    float uProgress,
    float uRole,
    float uPhase,
    float uDark,
    float3 uBackdrop
) {
    const float flutes = 11.0f;
    const float tilt = 0.12f;
    const float span = 0.52f;

    float p = clamp(uProgress, 0.0f, 1.0f);
    float2 safeRes = max(uResolution, float2(1.0f));
    float2 maxCoord = max(safeRes - float2(0.5f), float2(0.5f));
    float2 uv = fragCoord / safeRes;
    float minDim = min(safeRes.x, safeRes.y);

    float xTilt = uv.x + (uv.y - 0.5f) * tilt;
    float fluteCoord = xTilt * flutes;
    float fluteIdx = floor(fluteCoord);
    float fluteU = fract(fluteCoord);
    float fluteCenter = (fluteIdx + 0.5f) / flutes;

    float order = clamp((1.06f - fluteCenter) * (1.0f / 1.12f), 0.0f, 1.0f);
    float start = order * (1.0f - span);
    float localP = clamp((p - start) * (1.0f / span), 0.0f, 1.0f);

    float m = smoothstep(0.30f, 0.70f, localP);
    if (uRole > 0.5f && m <= 0.0005f) {
        return half4(0.0h);
    }
    if (uRole <= 0.5f && m >= 0.9999f) {
        return half4(half3(uBackdrop), half(1.0h));
    }

    float fluteEnv = sin(localP * kPi);
    if (fluteEnv <= 0.001f) {
        half3 plain = sampleRgb(content, fragCoord, maxCoord, uBackdrop);
        if (uRole > 0.5f) {
            half hm = half(m);
            return half4(plain * hm, hm);
        }
        return half4(plain, half(1.0h));
    }

    float signedU = fluteU * 2.0f - 1.0f;
    float lensCurve = sin(signedU * (kPi * 0.85f));
    float slideSign = uRole > 0.5f ? -(1.0f - localP) : localP;
    float dispPx = (lensCurve * 0.055f * fluteEnv + slideSign * 0.036f * fluteEnv) * minDim;
    float2 prismDir = float2(1.0f, tilt * 0.35f);
    float2 samplePos = fragCoord + prismDir * dispPx;

    float caPx = fluteEnv * fluteEnv * 0.024f * minDim * (0.45f + 0.55f * abs(signedU));
    half3 col;
    if (caPx > 0.65f) {
        float2 caStep = prismDir * caPx;
        col = half3(
            sampleRgb(content, samplePos + caStep, maxCoord, uBackdrop).r,
            sampleRgb(content, samplePos, maxCoord, uBackdrop).g,
            sampleRgb(content, samplePos - caStep, maxCoord, uBackdrop).b
        );
    } else {
        col = sampleRgb(content, samplePos, maxCoord, uBackdrop);
    }

    float glintShift = 0.04f * sin(uPhase + fluteIdx * 0.7f);
    float glintPos = mix(0.28f, 0.72f, localP) + glintShift;
    float dGlint = (fluteU - glintPos) * 5.0f;
    float spec = exp(-(dGlint * dGlint)) * fluteEnv;
    float edgeLine = smoothstep(0.82f, 1.0f, abs(signedU)) * fluteEnv;

    half specWeight = uDark > 0.5f ? half(0.22h) : half(0.26h);
    half edgeShade = uDark > 0.5f ? half(edgeLine * 0.28f) : half(edgeLine * 0.13f);
    half3 glintColor = uDark > 0.5f ? half3(0.88h, 0.94h, 1.0h) : half3(1.0h, 1.0h, 1.0h);
    col = clamp(col * (half(1.0h) - edgeShade) + glintColor * half(spec) * specWeight, half3(0.0h), half3(1.0h));

    if (uRole > 0.5f) {
        half hm = half(m);
        return half4(col * hm, hm);
    }
    return half4(col, half(1.0h));
}

// MARK: - 3. RIPPLE (水波涟漪)

[[ stitchable ]] half4 illustDetailRipple(
    float2 fragCoord,
    SwiftUI::Layer content,
    float2 uResolution,
    float uProgress,
    float uRole,
    float uPhase,
    float uDark,
    float3 uBackdrop
) {
    const float waveSoft = 0.10f;

    float p = clamp(uProgress, 0.0f, 1.0f);
    float2 safeRes = max(uResolution, float2(1.0f));
    float2 maxCoord = max(safeRes - float2(0.5f), float2(0.5f));
    float minDim = max(min(safeRes.x, safeRes.y), 1.0f);
    float2 iso = fragCoord / minDim;
    float2 isoRes = safeRes / minDim;

    float originY = 0.5f + 0.16f * sin(uPhase * 1.37f);
    float2 origin = float2(isoRes.x * 1.04f, isoRes.y * originY);
    float maxR = max(length(origin), length(origin - float2(0.0f, isoRes.y)));
    float waveR = mix(-waveSoft, maxR + waveSoft, p);

    float2 delta = iso - origin;
    float dist = length(delta);
    float d = dist - waveR;

    float m = 1.0f - smoothstep(-waveSoft, waveSoft, d);
    if (uRole > 0.5f && m <= 0.0005f) {
        return half4(0.0h);
    }
    if (uRole <= 0.5f && m >= 0.9999f) {
        return half4(half3(uBackdrop), half(1.0h));
    }

    float env = sin(p * kPi);
    float ring = exp(-abs(d) * 7.5f) * env;
    if (ring <= 0.004f) {
        half3 plain = sampleRgb(content, fragCoord, maxCoord, uBackdrop);
        if (uRole > 0.5f) {
            half hm = half(m);
            return half4(plain * hm, hm);
        }
        return half4(plain, half(1.0h));
    }

    float2 dir = delta / max(dist, 1e-4f);
    float wave = sin(d * 28.0f + p * 6.0f) * ring + 0.35f * sin(d * 52.0f + p * 10.0f) * ring * ring;
    float rolePush = uRole > 0.5f ? -0.022f * (1.0f - p) : 0.022f * p;
    float dispPx = (wave * 0.052f + rolePush * ring) * minDim;
    float2 samplePos = fragCoord + dir * dispPx;

    float caPx = ring * ring * 0.030f * minDim;
    half3 col;
    if (caPx > 0.65f) {
        float2 caStep = dir * caPx;
        col = half3(
            sampleRgb(content, samplePos + caStep, maxCoord, uBackdrop).r,
            sampleRgb(content, samplePos, maxCoord, uBackdrop).g,
            sampleRgb(content, samplePos - caStep, maxCoord, uBackdrop).b
        );
    } else {
        col = sampleRgb(content, samplePos, maxCoord, uBackdrop);
    }

    float crest = exp(-(d * d) * 320.0f) * env;
    float troughOffset = d + 0.045f;
    float trough = exp(-(troughOffset * troughOffset) * 180.0f) * env;
    half crestWeight = uDark > 0.5f ? half(0.24h) : half(0.20h);
    half troughShade = uDark > 0.5f ? half(trough * 0.20f) : half(trough * 0.11f);
    col = clamp(
        col * (half(1.0h) - troughShade) + half3(0.92h, 0.97h, 1.0h) * half(crest) * crestWeight,
        half3(0.0h),
        half3(1.0h)
    );

    if (uRole > 0.5f) {
        half hm = half(m);
        return half4(col * hm, hm);
    }
    return half4(col, half(1.0h));
}

// MARK: - 4. PAGE_CURL (仿真卷页)

static inline float curlEdgeAlpha(float2 q, float aspectH, float aa) {
    float bx = smoothstep(0.0f, aa, q.x) * (1.0f - smoothstep(1.0f - aa, 1.0f, q.x));
    float by = smoothstep(0.0f, aa, q.y) * (1.0f - smoothstep(aspectH - aa, aspectH, q.y));
    return bx * by;
}

static inline float curlOverhangShadow(float2 pOver, float aspectH, float shadowEnv, float uDark) {
    float outX = max(max(-pOver.x, pOver.x - 1.0f), 0.0f);
    float outY = max(max(-pOver.y, pOver.y - aspectH), 0.0f);
    float distScreen = length(float2(outX, outY)) * 0.5f;
    float strength = uDark > 0.5f ? 0.42f : 0.30f;
    return exp(-distScreen * 14.0f) * shadowEnv * strength;
}

static inline half3 curlStylePaperBack(half3 rawBack, float2 pOver, float aspectH, float invW, float uDark) {
    half3 paper = mix(half3(0.89h, 0.89h, 0.91h), half3(0.17h, 0.18h, 0.23h), half(uDark));
    half3 base = mix(paper, rawBack, half(0.42h));
    float edgeInset = min(min(pOver.x, 1.0f - pOver.x), min(pOver.y, aspectH - pOver.y));
    float rimWidth = max(invW * 3.5f, 1e-4f);
    float rimShade = (1.0f - smoothstep(0.0f, rimWidth, edgeInset)) * (uDark > 0.5f ? 0.22f : 0.14f);
    return base * half(1.0f - rimShade);
}

[[ stitchable ]] half4 illustDetailPageCurl(
    float2 fragCoord,
    SwiftUI::Layer content,
    float2 uResolution,
    float uProgress,
    float uRole,
    float uPhase,
    float uDark,
    float3 uBackdrop
) {
    const float rMax = 0.135f;
    const float rMin = rMax * 0.25f;

    float p = clamp(uProgress, 0.0f, 1.0f);
    float2 safeRes = max(uResolution, float2(1.0f));
    float2 maxCoord = max(safeRes - float2(0.5f), float2(0.5f));
    float invW = 1.0f / safeRes.x;
    float aspectH = safeRes.y * invW;
    float2 pos = fragCoord * invW;

    float2 axisN = normalize(float2(1.0f, 0.065f));
    float sMax = axisN.x + axisN.y * aspectH;
    float env = sin(p * kPi);
    float radius = rMin + (rMax - rMin) * env;
    float cStart = sMax + 0.015f;
    float cEnd = -rMin - 0.015f;
    float c = mix(cStart, cEnd, p);

    float s = dot(pos, axisN);
    float dx = s - c;
    float shadowEnv = smoothstep(0.0f, 0.05f, p) * (1.0f - smoothstep(0.95f, 1.0f, p));

    // Bottom page (revealed next page)
    if (uRole <= 0.5f) {
        if (dx < -0.01f) {
            return half4(half3(uBackdrop), half(1.0h));
        }
        half3 underCol = sampleRgb(content, fragCoord, maxCoord, uBackdrop);
        float shadowDist = max(dx - radius, 0.0f);
        float shadowStrength = uDark > 0.5f ? 0.52f : 0.38f;
        float castShadow = exp(-shadowDist * 10.0f) * shadowEnv * shadowStrength;
        underCol *= half(1.0f - castShadow);
        return half4(underCol, half(1.0h));
    }

    // Top page (curling current page)
    if (dx > radius) {
        return half4(0.0h);
    }

    float aa = clamp(invW * 1.5f, 1e-4f, min(0.25f, aspectH * 0.25f));

    if (dx >= 0.0f) {
        float uCyl = clamp(dx / max(radius, 1e-4f), 0.0f, 0.99999f);
        float theta = asin(uCyl);

        // Upper cylinder arc (paper back closer to viewer)
        float arcBack = radius * (kPi - theta);
        float2 pBack = pos + (arcBack - dx) * axisN;
        float backMask = curlEdgeAlpha(pBack, aspectH, aa);

        half3 backCol = half3(0.0h);
        if (backMask > 0.001f) {
            backCol = curlStylePaperBack(
                sampleRgb(content, pBack * safeRes.x, maxCoord, uBackdrop),
                pBack, aspectH, invW, uDark
            );
            float dSpec = (uCyl - 0.42f) * 3.8f;
            float specFade = smoothstep(0.0f, 0.20f, uCyl);
            float spec = exp(-(dSpec * dSpec)) * specFade * (uDark > 0.5f ? 0.16f : 0.14f);
            float lit = 0.60f + 0.36f * cos(theta);
            backCol = clamp(backCol * half(lit) + half3(half(spec)), half3(0.0h), half3(1.0h));
        }

        if (backMask >= 0.999f) {
            return half4(backCol, half(1.0h));
        }

        // Lower cylinder arc (curving front face)
        float arcFront = radius * theta;
        float2 pFront = pos + (arcFront - dx) * axisN;
        float frontMask = curlEdgeAlpha(pFront, aspectH, aa);

        half3 frontCol = half3(0.0h);
        if (frontMask > 0.001f) {
            frontCol = sampleRgb(content, pFront * safeRes.x, maxCoord, uBackdrop);
            float litFront = 0.80f + 0.20f * cos(theta);
            float frontShadow = curlOverhangShadow(pBack, aspectH, shadowEnv, uDark);
            frontCol *= half(litFront * (1.0f - frontShadow));
        }

        float outAlpha = backMask + frontMask * (1.0f - backMask);
        if (outAlpha <= 0.0005f) {
            return half4(0.0h);
        }
        half hAlpha = half(outAlpha);
        half3 premul = backCol * half(backMask) + frontCol * half(frontMask * (1.0f - backMask));
        return half4(clamp(premul, half3(0.0h), half3(hAlpha)), hAlpha);
    }

    // Left of cylinder: check flipped paper back overhang
    float2 pFlap = pos + (kPi * radius - 2.0f * dx) * axisN;
    float flapMask = curlEdgeAlpha(pFlap, aspectH, aa);

    half3 flapCol = half3(0.0h);
    if (flapMask > 0.001f) {
        flapCol = curlStylePaperBack(
            sampleRgb(content, pFlap * safeRes.x, maxCoord, uBackdrop),
            pFlap, aspectH, invW, uDark
        );
        float flapLit = mix(0.88f, 0.96f, exp(dx * 5.0f));
        flapCol *= half(flapLit);
    }

    if (flapMask >= 0.999f) {
        return half4(flapCol, half(1.0h));
    }

    half3 flatFront = sampleRgb(content, fragCoord, maxCoord, uBackdrop);
    float flatShadow = curlOverhangShadow(pFlap, aspectH, shadowEnv, uDark);
    flatFront *= half(1.0f - flatShadow);

    half3 blended = mix(flatFront, flapCol, half(flapMask));
    return half4(blended, half(1.0h));
}

// MARK: - 5. LUMA_BLOOM (胶片光融)

[[ stitchable ]] half4 illustDetailLumaBloom(
    float2 fragCoord,
    SwiftUI::Layer content,
    float2 uResolution,
    float uProgress,
    float uRole,
    float uPhase,
    float uDark,
    float3 uBackdrop
) {
    const float edge = 0.22f;
    const float sweepWeight = 0.52f;

    float p = clamp(uProgress, 0.0f, 1.0f);
    float2 safeRes = max(uResolution, float2(1.0f));
    float2 maxCoord = max(safeRes - float2(0.5f), float2(0.5f));
    float2 uv = fragCoord / safeRes;
    float minDim = min(safeRes.x, safeRes.y);

    float sweep = clamp((1.0f - uv.x) + (uv.y - 0.5f) * 0.10f, 0.0f, 1.0f);
    float pMapped = mix(-edge, 1.0f + edge, p);

    if (uRole > 0.5f && pMapped <= sweepWeight * sweep - edge) {
        return half4(0.0h);
    }
    if (uRole <= 0.5f && pMapped >= (1.0f - sweepWeight) + sweepWeight * sweep + edge) {
        return half4(half3(uBackdrop), half(1.0h));
    }

    float env = sin(p * kPi);
    float waveX = 1.0f - p;
    float dWave = uv.x - waveX;
    float flareCenterY = 0.45f + 0.12f * sin(uPhase);
    float dy = (uv.y - flareCenterY) * 2.8f;
    float leakCore = exp(-(dWave * dWave) * 24.0f) * env;
    float flareStreak = exp(-(dWave * dWave) * 120.0f) * exp(-(dy * dy)) * env;

    float zoom = uRole > 0.5f ? (1.0f - 0.048f * (1.0f - p)) : (1.0f - 0.042f * p);
    float driftX = uRole > 0.5f ? (0.024f * (1.0f - p)) : (-0.024f * p);
    float2 samplePos = (uv - 0.5f) * zoom * safeRes + 0.5f * safeRes + float2(driftX * safeRes.x, 0.0f);

    float caPx = leakCore * 0.015f * minDim;
    half3 col;
    if (caPx > 0.65f) {
        col = half3(
            sampleRgb(content, samplePos + float2(caPx, 0.0f), maxCoord, uBackdrop).r,
            sampleRgb(content, samplePos, maxCoord, uBackdrop).g,
            sampleRgb(content, samplePos - float2(caPx, 0.0f), maxCoord, uBackdrop).b
        );
    } else {
        col = sampleRgb(content, samplePos, maxCoord, uBackdrop);
    }

    float m = 1.0f;
    if (uRole > 0.5f) {
        float luma = clamp(dot(float3(col), float3(0.299f, 0.587f, 0.114f)), 0.0f, 1.0f);
        float field = mix(1.0f - luma, sweep, sweepWeight);
        m = smoothstep(field - edge, field + edge, pMapped);
        if (m <= 0.0005f) {
            return half4(0.0h);
        }
    }

    half3 warmAmber = half3(1.0h, 0.76h, 0.46h);
    half3 roseEdge = half3(0.98h, 0.50h, 0.68h);
    half3 leakTint = mix(warmAmber, roseEdge, half(clamp(uv.y * 0.85f, 0.0f, 1.0f)));

    if (uDark > 0.5f) {
        half3 glow = leakTint * half(leakCore * 0.30f) + half3(1.0h, 0.92h, 0.82h) * half(flareStreak * 0.26f);
        col = clamp(col + glow, half3(0.0h), half3(1.0h));
    } else {
        col = mix(col, leakTint, half(leakCore * 0.22f));
        col = clamp(col + half3(1.0h, 0.90h, 0.78h) * half(flareStreak * 0.20f), half3(0.0h), half3(1.0h));
    }

    if (uRole > 0.5f) {
        float emergeGlow = 4.0f * m * (1.0f - m) * env * (uDark > 0.5f ? 0.14f : 0.08f);
        col = clamp(col + warmAmber * half(emergeGlow), half3(0.0h), half3(1.0h));
        half hm = half(m);
        return half4(col * hm, hm);
    }
    return half4(col, half(1.0h));
}
