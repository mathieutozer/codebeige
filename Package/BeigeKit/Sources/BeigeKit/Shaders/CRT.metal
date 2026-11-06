#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Beam reconstruction inspired by Timothy Lottes' public-domain CRT shader:
// https://github.com/libretro/slang-shaders/blob/master/crt/shaders/crt-lottes.slang
// Sample source pixel centres, then reconstruct continuous horizontal light
// and overlapping scanline beams, with explicit sRGB transfer functions at the
// SwiftUI layer boundary. A linear drawing group alone does not linearize the
// samples exposed by Layer.sample on all render paths.
static float3 toLinear(float3 color) {
    color = max(color, float3(0.0));
    return select(color / 12.92, pow((color + 0.055) / 1.055, float3(2.4)), color > 0.04045);
}

static float3 toSRGB(float3 color) {
    color = max(color, float3(0.0));
    return select(color * 12.92, 1.055 * pow(color, float3(1.0 / 2.4)) - 0.055, color > 0.0031308);
}

static float gaussian(float distance, float variance) {
    return exp(-0.5 * distance * distance / variance);
}

[[ stitchable ]] half4 beigeCRT(
    float2 position, SwiftUI::Layer layer, float2 size, float2 pixelPitch,
    float3 tint, float3 ground, float monochrome, float curve) {
    pixelPitch = max(pixelPitch, float2(0.001));
    size = max(size, float2(1.0));
    float alpha = layer.sample(position).a;
    // The tube's bulge, as CRTCurve.sourcePoint: each point shows the picture from a little
    // further out, and past the picture's edge the tube is dark.
    if (curve > 0.0) {
        float2 centered = position / size - 0.5;
        float2 source = 0.5 + centered * (1.0 + curve * dot(centered, centered));
        if (any(source < 0.0) || any(source > 1.0)) {
            return half4(0.0, 0.0, 0.0, alpha);
        }
        position = source * size;
    }
    float2 sourcePosition = position / pixelPitch;
    float2 nearest = floor(sourcePosition) + 0.5;
    float2 distance = sourcePosition - nearest;
    float2 footprint = fwidth(sourcePosition);
    // Approximate integration over the output pixel's area. The beams widen
    // as the image shrinks, suppressing undersampled scanlines and moire.
    float2 pixelVariance = footprint * footprint / 12.0;
    float horizontalVariance = 0.52 * 0.52 + pixelVariance.x;
    float2 glowVariance = float2(0.9 * 0.9) + pixelVariance;
    float2 inset = min(pixelPitch * 0.5, size * 0.5);
    float3 beam = float3(0.0);
    float beamWeight = 0.0;
    float3 glow = float3(0.0);
    float glowWeight = 0.0;

    for (int y = -2; y <= 2; ++y) {
        float3 row = float3(0.0);
        float rowWeight = 0.0;
        for (int x = -2; x <= 2; ++x) {
            float2 offset = float2(x, y);
            float2 samplePosition = clamp((nearest + offset) * pixelPitch, inset, size - inset);
            float3 color = toLinear(float3(layer.sample(samplePosition).rgb));
            float weight = gaussian(float(x) - distance.x, horizontalVariance);
            row += color * weight;
            rowWeight += weight;
            float halo = gaussian(float(x) - distance.x, glowVariance.x)
                       * gaussian(float(y) - distance.y, glowVariance.y);
            glow += color * halo;
            glowWeight += halo;
        }
        row /= rowWeight;
        float luminance = saturate(dot(row, float3(0.2126, 0.7152, 0.0722)));
        // Bright phosphor spreads a little further than a dim beam.
        float sigma = mix(0.40, 0.46, luminance);
        float variance = sigma * sigma + pixelVariance.y;
        float weight = gaussian(float(y) - distance.y, variance)
                     / sqrt(2.0 * M_PI_F * variance);
        beam += row * weight;
        beamWeight += weight;
    }

    // Below two output pixels per source row, average out the beam envelope
    // instead of letting its unresolved peaks turn into dark/light bands.
    float resolved = 1.0 - smoothstep(0.5, 1.0, footprint.y);
    beam = mix(beam / beamWeight, beam, resolved);

    // Preserve average brightness while adding a small, wider light spread.
    // No RGB mask: monochrome Macs retain neutral white phosphor.
    float3 phosphor = mix(beam, glow / glowWeight, 0.045);
    // A monochrome tube (green, amber, paper white) glows its own colour over its dark glass.
    if (monochrome > 0.5) {
        float lit = saturate(dot(phosphor, float3(0.2126, 0.7152, 0.0722)));
        phosphor = mix(toLinear(ground), toLinear(tint), lit);
    }
    float2 uv = position / size * 2.0 - 1.0;
    float edge = 1.0 - 0.018 * dot(uv * uv, uv * uv);
    return half4(half3(toSRGB(phosphor * edge)), alpha);
}
