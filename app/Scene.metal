#include <metal_stdlib>
using namespace metal;

// Number each of 16 equal-width columns so a camera can identify which part
// of the incoming video signal the portrait panel actually displays.
constant ushort digits[] = {
    0b111101101101111, 0b010110010010111, 0b111001111100111,
    0b111001111001111, 0b101101111001001, 0b111100111001111,
    0b111100111101111, 0b111001001001001, 0b111101111101111,
    0b111101111001111
};
bool digitInk(uint digit, float2 at) {
    if (any(at < 0) || any(at >= 1)) return false;
    uint2 cell = uint2(at * float2(3,5));
    return (digits[digit] >> (14 - cell.y * 3 - cell.x)) & 1;
}

float3 signalMap(float2 uv) {
    float2 grid = uv * float2(16, 8);
    uint column = uint(grid.x);
    float2 local = fract(grid);
    float3 palette[] = {float3(0.62,0.16,0.11), float3(0.58,0.39,0.06),
                        float3(0.07,0.47,0.35), float3(0.13,0.30,0.62)};
    float3 color = palette[column % 4] * (uint(grid.y) % 2 ? 0.78 : 1.0);
    float2 label = (local - float2(0.12,0.24)) / float2(0.33,0.52);
    bool mark = digitInk(column / 10, label) || digitInk(column % 10, label - float2(1.29,0));
    if (mark) return float3(1);
    if (local.x < 0.027 || local.y < 0.033) return float3(0.03);
    return color;
}

// Top to bottom: vertical pixels, horizontal pixels, and vertical RGB
// subpixels. Left to right: alternate groups of 1, 2, 3, and 4 units.
float3 stripeChart(float2 position, float2 uv) {
    uint row = min(uint(uv.y * 3), 2u);
    uint group = 1 + min(uint(uv.x * 4), 3u);
    uint2 xy = uint2(position);
    uint3 k = row == 2 ? 3 * xy.x + uint3(0,1,2) : uint3(row == 0 ? xy.x : xy.y);
    float3 weight = float3((k / group) & 1u);
    return mix(float3(0.14), float3(0.85), weight);
}

float3 panelBorder(float2 uv) {
    float2 p = (uv - 0.5) * float2(1, 2);
    float2 edge = (0.5 - abs(uv - 0.5)) * float2(1, 2);
    float d = min(edge.x, edge.y);
    if (d < 0.018) return float3(0.12, 0.76, 0.49);
    if (d < 0.037) return float3(0.92, 0.45, 0.08);
    if (abs(length(p) - 0.30) < 0.012) return float3(1);
    if (abs(p.x) < 0.009 || abs(p.y) < 0.009) return float3(0.40);
    return float3(0.05, 0.12, 0.21);
}

// Across each row: a shared dark reference, left-only, right-only, then a
// shared light reference. A resolved eye channel should suppress one patch.
float3 channelChart(float2 position, float2 uv, bool swapEyes) {
    uint band = min(uint(uv.y * 8), 7u);
    float3 rgb = float3(0,1,2);
    float2 pixel = floor(position);
    float3 phase = float3(pixel.x * 0.5);
    if (band == 1) phase = pixel.y * 0.5;
    if (band == 2) phase = (pixel.x + pixel.y) * 0.5;
    if (band == 3) phase = (pixel.x * 3 + rgb) * 0.5;
    if (band >= 4) {
        float slope = band < 6 ? 1.0/3 : 1.0/6;
        if (band & 1) slope = -slope;
        phase = (pixel.x + rgb/3 + slope*pixel.y) * 0.5;
    }
    float3 right = step(float3(0.5), fract(phase + 0.01));
    if (swapEyes) right = 1 - right;
    float3 signal = uv.x < 0.13 ? float3(0) : uv.x < 0.5 ? 1 - right :
                    uv.x < 0.87 ? right : float3(1);
    if (fract(uv.y*8) < 0.025) signal = 0;
    return mix(float3(0.025), float3(0.48), signal);
}

vertex float4 screenVertex(uint id [[vertex_id]]) {
    const float2 vertices[] = {{-1,-1}, {3,-1}, {-1,3}};
    return float4(vertices[id], 0, 1);
}

float hitSphere(float3 eye, float3 ray, float3 center, float radius) {
    float3 offset = eye - center;
    float b = dot(ray, offset);
    float d = b*b - dot(offset, offset) + radius*radius;
    return d >= 0 ? -b - sqrt(d) : 1e6;
}

float3 planetScene(float2 uv, float2 eyeXY, float distanceMM, float time) {
    // Off-axis rays through the fixed 68.04 x 136.08 mm physical aperture.
    float3 eye = float3(eyeXY, distanceMM);
    float3 panel = float3((uv - 0.5) * float2(68.04, -136.08), 0);
    float3 ray = normalize(panel - eye);
    float3 light = normalize(float3(-0.7, 1, 0.8));
    float3 planet = float3(0, 0, -9);
    float3 moon = planet + float3(26*cos(time*0.5), 9*sin(time*0.5), 24*sin(time*0.5));
    float dist = hitSphere(eye, ray, planet, 16);
    float moonDist = hitSphere(eye, ray, moon, 3.4);
    float3 background = mix(float3(0.02,0.03,0.065), float3(0.05,0.10,0.18), 1-uv.y);
    float2 cells = uv * float2(32, 64);
    float seed = fract(sin(dot(floor(cells), float2(31.7, 97.3))) * 1527.17);
    float star = (1-smoothstep(0.009, 0.042, length(fract(cells)-0.5))) * step(0.79,seed);
    float3 color = background + star*0.55;
    if (dist < 1e5) {
        float3 n = normalize(eye + dist*ray - planet);
        float bands = 0.5 + 0.5*sin(n.y*33 + 0.9*sin(6*n.x+time*0.3));
        color = mix(float3(0.66,0.26,0.12), float3(1.0,0.78,0.49), bands);
        color *= 0.19 + 0.81*max(0.0, dot(n,light));
    }
    float3 normal = normalize(float3(-0.23,0.90,0.38));
    float ringDist = dot(planet-eye,normal) / dot(ray,normal);
    float radius = length(eye + ringDist*ray - planet);
    if (ringDist > 0 && ringDist < dist && radius > 19 && radius < 29) {
        float gap = smoothstep(0.1,0.45,abs(radius-24.3));
        float stripe = 0.55 + 0.35*cos(radius*5);
        color = mix(color, float3(0.94,0.78,0.55)*stripe, gap*0.9);
        if (gap > 0.5) dist = ringDist;
    }
    if (moonDist < dist) {
        float3 n = normalize(eye + moonDist*ray - moon);
        color = float3(0.50,0.80,0.92)*(0.18+0.82*max(0.0,dot(n,light)));
    }
    return color;
}

float3 eyeImage(float2 uv, bool right, constant Frame &frame, texture2d<float> stereoImage) {
    if (frame.mode == MN1SideBySideLabels || frame.mode == MN1StereoLabels) {
        // L on coral and R on blue. The marks also work without colour vision.
        float2 p = (uv - 0.5)*float2(1,2);
        bool stem = abs(p.x + 0.13) < 0.028 && abs(p.y) < 0.20;
        bool foot = abs(p.y-0.17) < 0.028 && abs(p.x) < 0.15;
        float2 q = (p-float2(-0.08,-0.09))/float2(0.23,0.105);
        bool loop = abs(length(q)-1) < 0.16 && p.x > -0.13;
        bool leg = abs(p.x-(p.y*0.95-0.04)) < 0.035 && p.y >= 0 && p.y < 0.20;
        float3 color = right ? float3(0.06,0.24,0.65) : float3(0.63,0.13,0.07);
        return (stem || (right ? loop || leg : foot)) ? float3(1) : color;
    }
    if (frame.hasImage) {
        constexpr sampler filtering(coord::normalized, address::clamp_to_edge, filter::linear);
        float eyeAspect = 0.5 * stereoImage.get_width() / stereoImage.get_height();
        float2 scale = float2(max(1.0, 0.5/eyeAspect), max(1.0, eyeAspect/0.5));
        float2 local = (uv-0.5)*scale+0.5;
        if (any(local<0) || any(local>1)) return float3(0);
        float halfTexel = 1.0 / stereoImage.get_width();
        local.x = (clamp(local.x,halfTexel,1-halfTexel) + float(right))*0.5;
        return stereoImage.sample(filtering,local).rgb;
    }
    float eyeX = frame.mode == MN1Mono ? 0 : (right ? 31.5 : -31.5);
    return planetScene(uv, frame.headMM + float2(eyeX,0), frame.distanceMM, frame.time);
}

fragment float4 panelFragment(float4 position [[position]],
                             constant Frame &frame [[buffer(0)]],
                             texture2d<float> stereoImage [[texture(0)]]) {
    float2 uv = position.xy / frame.size;
    if (frame.mode == MN1SignalMap) return float4(signalMap(uv), 1);
    // On the 3840x2160 link the panel shows columns [1380, 2460).
    float2 panel = position.xy - float2(frame.panelLeft, 0);
    uv.x = panel.x / frame.panelWidth;
    if (uv.x < 0 || uv.x >= 1) return float4(0,0,0,1);
    if (frame.mode == MN1Stripes) return float4(stripeChart(panel, uv), 1);
    if (frame.mode == MN1Border) return float4(panelBorder(uv), 1);
    if (frame.mode == MN1Channels || frame.mode == MN1ChannelsReversed)
        return float4(channelChart(panel, uv, frame.mode == MN1ChannelsReversed), 1);
    if (frame.mode == MN1Stereo || frame.mode == MN1StereoLabels) {
        // Both eyes cover the entire aperture. The precision of the phase
        // depends on evaluating it in physical pixel coordinates, before RGB mixing.
        constant MN1Mask &o = frame.mask;
        uint2 pixel = uint2(panel);
        uint phase = pixel.x * o.step_x + pixel.y * o.step_y + 0x40000000u;
        uint3 subpixel = phase + uint3(o.red, o.green, o.blue);
        float3 left = eyeImage(uv, false, frame, stereoImage);
        float3 right = eyeImage(uv, true, frame, stereoImage);
        return float4(select(left, right, subpixel >= 0x80000000u), 1);
    }
    bool right = frame.mode != MN1Mono && uv.x >= 0.5;
    if (frame.mode != MN1Mono) uv.x = fract(uv.x * 2);
    return float4(eyeImage(uv, right, frame, stereoImage), 1);
}
