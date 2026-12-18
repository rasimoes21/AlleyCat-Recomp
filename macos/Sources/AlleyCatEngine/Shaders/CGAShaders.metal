// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
#include <metal_stdlib>
using namespace metal;

struct CGAUniforms {
    float2 outputSize;
    float2 targetSize;
    uint displayMode;   // 0 = Crisp 4:3, 1 = CRT 1984, 2 = Integer Pixel Perfect
    float timeSeconds;
    float2 _pad;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

// IBM 5153 RGBI 16-color palette (normalized sRGB-ready values)
constant float3 kRGBIPalette[16] = {
    float3(0.000, 0.000, 0.000), // 0: Black
    float3(0.000, 0.000, 0.667), // 1: Blue
    float3(0.000, 0.667, 0.000), // 2: Green
    float3(0.000, 0.667, 0.667), // 3: Cyan
    float3(0.667, 0.000, 0.000), // 4: Red
    float3(0.667, 0.000, 0.667), // 5: Magenta
    float3(0.667, 0.333, 0.000), // 6: Brown
    float3(0.667, 0.667, 0.667), // 7: Light Gray
    float3(0.333, 0.333, 0.333), // 8: Dark Gray
    float3(0.333, 0.333, 1.000), // 9: Light Blue
    float3(0.333, 1.000, 0.333), // 10: Light Green
    float3(0.333, 1.000, 1.000), // 11: Light Cyan
    float3(1.000, 0.333, 0.333), // 12: Light Red
    float3(1.000, 0.333, 1.000), // 13: Light Magenta
    float3(1.000, 1.000, 0.333), // 14: Yellow
    float3(1.000, 1.000, 1.000)  // 15: White
};

vertex VertexOut cgaVertex(uint vertexID [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 uvs[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };

    VertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = uvs[vertexID];
    return out;
}

static inline float3 fetchCGA(texture2d<uint, access::read> tex, int2 coord) {
    int2 clamped = clamp(coord, int2(0, 0), int2(319, 199));
    uint idx = tex.read(uint2(clamped)).r & 0x0Fu;
    return kRGBIPalette[idx];
}

// Sharp anti-aliased pixel-art sampling in 320x200 texel space
static inline float3 sampleSharpCGA(texture2d<uint, access::read> tex, float2 uv, float2 targetSize) {
    const float2 texSize = float2(320.0, 200.0);
    float2 texel = uv * texSize;
    float2 center = floor(texel - 0.5) + 0.5;
    float2 delta = texel - center;
    float2 pixelFootprint = max(texSize / max(targetSize, float2(1.0)), float2(0.001));
    float2 blend = clamp((delta - (0.5 - pixelFootprint * 0.5)) / pixelFootprint, 0.0, 1.0);

    int2 base = int2(floor(texel - 0.5));
    float3 c00 = fetchCGA(tex, base + int2(0, 0));
    float3 c10 = fetchCGA(tex, base + int2(1, 0));
    float3 c01 = fetchCGA(tex, base + int2(0, 1));
    float3 c11 = fetchCGA(tex, base + int2(1, 1));

    float3 top = mix(c00, c10, blend.x);
    float3 bot = mix(c01, c11, blend.x);
    return mix(top, bot, blend.y);
}

static inline float2 barrelDistort(float2 uv, float amount) {
    float2 centered = uv * 2.0 - 1.0;
    float r2 = dot(centered, centered);
    centered *= 1.0 + amount * r2;
    return centered * 0.5 + 0.5;
}

fragment float4 cgaFragment(
    VertexOut in [[stage_in]],
    constant CGAUniforms &uniforms [[buffer(0)]],
    texture2d<uint, access::read> cgaFrame [[texture(0)]]
) {
    float2 uv = in.uv;
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    if (uniforms.displayMode == 2u) {
        int2 coord = int2(clamp(floor(uv * float2(320.0, 200.0)), float2(0.0), float2(319.0, 199.0)));
        return float4(fetchCGA(cgaFrame, coord), 1.0);
    }

    if (uniforms.displayMode == 0u) {
        float3 col = sampleSharpCGA(cgaFrame, uv, uniforms.targetSize);
        return float4(col, 1.0);
    }

    // Mode 1: CRT 1984 (IBM 5153 subtle curvature, scanlines, RGB triad, vignette)
    float2 curvedUV = barrelDistort(uv, 0.045);
    if (curvedUV.x < 0.0 || curvedUV.x > 1.0 || curvedUV.y < 0.0 || curvedUV.y > 1.0) {
        return float4(0.015, 0.015, 0.02, 1.0);
    }

    float3 col = sampleSharpCGA(cgaFrame, curvedUV, uniforms.targetSize);

    // Subtle horizontal phosphor bloom from neighbors
    float3 left = sampleSharpCGA(cgaFrame, curvedUV - float2(1.0 / 320.0, 0.0), uniforms.targetSize);
    float3 right = sampleSharpCGA(cgaFrame, curvedUV + float2(1.0 / 320.0, 0.0), uniforms.targetSize);
    col = mix(col, max(col, 0.35 * (left + right)), 0.16);

    // 200 CGA scanlines
    float scanPhase = curvedUV.y * 200.0 * 3.14159265 * 2.0;
    float scanline = 0.86 + 0.14 * sin(scanPhase - 1.5707963);
    col *= scanline;

    // Subtle aperture grille
    float pixelX = curvedUV.x * uniforms.targetSize.x;
    float grille = 0.96 + 0.04 * sin(pixelX * 3.14159265);
    col *= grille;

    // Gentle edge vignette & glass bezel reflection
    float2 edge = curvedUV * (1.0 - curvedUV);
    float vignette = clamp(pow(edge.x * edge.y * 16.0, 0.18), 0.72, 1.0);
    col *= vignette;

    return float4(saturate(col * 1.05), 1.0);
}
