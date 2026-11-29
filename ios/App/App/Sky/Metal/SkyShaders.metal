#include <metal_stdlib>
using namespace metal;

struct SkyInstance {
    float2 position;
    float2 positionPadding;
    float4 color0;
    float4 color1;
    float4 color2;
    float size;
    uint flags;
    float turbulence;
    uint tailPadding;
    float4 surface;
    float4 orientation;
    float4 atmosphere;
};

struct SkyLine {
    float2 position;
    float2 positionPadding;
    float4 color;
};

struct SkyUniforms {
    float2 center;
    float2 viewport;
    float scale;
    float time;
    float4 spectrum;
};

struct SkyVertexOut {
    float4 position [[position]];
    float2 uv;
    float4 color0;
    float4 color1;
    float4 color2;
    uint flags [[flat]];
    float turbulence;
    float spectrumLow;
    float spectrumHigh;
    uint family [[flat]];
    float4 surface;
    float4 orientation;
    float4 atmosphere;
};

float2 worldToNDC(float2 world, constant SkyUniforms &uniforms) {
    float2 screen = uniforms.viewport * 0.5 + (world - uniforms.center) * uniforms.scale;
    return float2(screen.x / (uniforms.viewport.x * 0.5) - 1.0,
                  1.0 - screen.y / (uniforms.viewport.y * 0.5));
}

vertex SkyVertexOut skyInstanceVertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant SkyInstance *instances [[buffer(0)]],
    constant SkyUniforms &uniforms [[buffer(1)]]) {
    const float2 corners[6] = {
        float2(-1, -1), float2(1, -1), float2(-1, 1),
        float2(-1, 1), float2(1, -1), float2(1, 1)
    };
    SkyInstance instance = instances[instanceID];
    float2 corner = corners[vertexID];
    float ringScale = (instance.flags & 2) != 0 ? instance.surface.w : 1.0;
    float audioScale = 1.0;
    if ((instance.flags & 1) != 0) audioScale += uniforms.spectrum.x * 0.04;
    if ((instance.flags & 0x200) != 0) audioScale += uniforms.spectrum.y * 0.06;
    if ((instance.flags & 0x1000) != 0) audioScale += (sin(uniforms.time * 1.15) + 1.0) * 0.035;
    bool backdrop = (instance.flags & 0x800) != 0;
    bool planet = (instance.flags & 2) != 0;
    float pixelsPerPoint = max(1.0, uniforms.spectrum.w);
    float cameraScale = uniforms.scale / pixelsPerPoint;
    float near = smoothstep(0.5, 2.6, cameraScale);
    float focus = smoothstep(1.5, 5.0, cameraScale);
    bool selected = (instance.flags & 0x4000) != 0;
    bool glow = (instance.flags & 1) != 0;
    // Catalogue cores have a point-space semantic minimum, independent of world zoom.
    // 0x8000 is an album core/halo; backdrop particles never inherit this treatment.
    bool album = (instance.flags & 0x8000) != 0;
    // The overview minimum is large enough for an album to read as a star, not a speck.
    float radius = album ? mix(4.2, 5.4, near) : instance.size;
    if ((instance.flags & 0x200) != 0) radius *= 1.12;
    if (selected) radius = mix(3.3, 9.0, focus);
    if (glow) radius = selected ? mix(12.0, 56.0, focus) : mix(9.0, 17.0, near);
    if (backdrop) radius = instance.size;
    if (planet) radius = instance.size * ringScale; // CPU-shared projection and culling bounds
    float2 pixelOffset = corner * radius * pixelsPerPoint * audioScale;
    float2 ndcOffset = float2(pixelOffset.x / (uniforms.viewport.x * 0.5),
                              -pixelOffset.y / (uniforms.viewport.y * 0.5));
    SkyVertexOut out;
    float2 backdropOffset = float2(fract(-uniforms.center.x * instance.turbulence * 0.00009), fract(uniforms.center.y * instance.turbulence * 0.00009));
    float2 backdropPosition = fract(instance.position + backdropOffset) * 2.0 - 1.0;
    out.position = float4((backdrop ? backdropPosition : worldToNDC(instance.position, uniforms)) + ndcOffset, 0, 1);
    out.uv = corner * 0.5 + 0.5;
    out.color0 = instance.color0;

    out.color1 = instance.color1;
    out.color2 = instance.color2;
    out.flags = instance.flags;
    out.family = instance.tailPadding;
    out.surface = instance.surface;
    out.orientation = instance.orientation;
    out.orientation.z += uniforms.time * instance.orientation.y;
    out.atmosphere = instance.atmosphere;
    out.turbulence = instance.turbulence;
    if (planet) out.color2.a = ringScale;
    out.spectrumLow = uniforms.spectrum.x;
    out.spectrumHigh = (instance.flags & 0x400) != 0 ? uniforms.spectrum.z : 0.0;
    return out;
}

vertex SkyVertexOut skyLineVertex(
    uint vertexID [[vertex_id]],
    constant SkyLine *lines [[buffer(0)]],
    constant SkyUniforms &uniforms [[buffer(1)]]) {
    SkyVertexOut out;
    out.position = float4(worldToNDC(lines[vertexID].position, uniforms), 0, 1);
    out.uv = float2(0.5);
    out.color0 = lines[vertexID].color;
    float cameraScale = uniforms.scale / max(1.0, uniforms.spectrum.w);
    float lengthInPoints = lines[vertexID].positionPadding.x * cameraScale;
    // A faint floor keeps an artist's figure legible in the overview; it still sharpens on approach.
    float reveal = lines[vertexID].positionPadding.y > 0 ? 1.0 : mix(0.4, 1.0, smoothstep(0.35, 1.7, cameraScale));
    float local = 1.0 - smoothstep(0.6, 1.1, lengthInPoints / (min(uniforms.viewport.x, uniforms.viewport.y) / max(1.0, uniforms.spectrum.w)));
    out.color0.a *= reveal * local;
    out.color1 = lines[vertexID].color;
    out.color2 = lines[vertexID].color;
    out.flags = 0;
    out.family = 0;
    out.surface = float4(0);
    out.orientation = float4(0);
    out.atmosphere = float4(0);
    out.turbulence = 0;
    out.spectrumLow = 0;
    out.spectrumHigh = 0;
    return out;
}

fragment float4 skyStarFragment(SkyVertexOut in [[stage_in]]) {
    float radius = length(in.uv - 0.5) * 2.0;
    if ((in.flags & 0x2000) != 0) {
        float haze = pow(max(0.0, 1.0 - radius), 3.2) * in.color0.a;
        return float4(in.color0.rgb, haze);
    }
    if ((in.flags & 0x8000) != 0) {
        float core = 1.0 - smoothstep(0.25, 0.66, radius);
        float corona = exp(-radius * radius * 5.5) * 0.18;
        float2 axis = abs(in.uv * 2.0 - 1.0);
        float rays = exp(-min(axis.x, axis.y) * 48.0) * pow(max(0.0, 1.0 - radius), 2.0) * 0.18;
        return float4(mix(in.color0.rgb, float3(1.0), core * 0.30),
                      in.color0.a * min(1.0, core + corona + rays));
    }
    float core = smoothstep(1.0, 0.05, radius);
    float spike = max(smoothstep(0.08, 0.0, abs(in.uv.x - 0.5)),
                      smoothstep(0.08, 0.0, abs(in.uv.y - 0.5))) * smoothstep(1.0, 0.0, radius);
    float spikeStrength = 0.5 + in.spectrumHigh * 1.15;
    return float4(in.color0.rgb * (core + spike * spikeStrength), in.color0.a * max(core, spike * (0.35 + in.spectrumHigh * 0.3)));
}

fragment float4 skyGlowFragment(SkyVertexOut in [[stage_in]]) {
    float radius = length(in.uv - 0.5) * 2.0;
    float alpha = pow(max(0.0, 1.0 - radius), 2.4) * in.color0.a * (1.0 + in.spectrumLow * 0.16);
    return float4(in.color0.rgb, alpha);
}

fragment float4 skyLineFragment(SkyVertexOut in [[stage_in]]) {
    return in.color0;
}

float skyNoise(float3 p) {
    float3 cell = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float n = dot(cell, float3(1, 57, 113));
    float4 a = fract(sin(n + float4(0, 1, 57, 58)) * 43758.5453);
    float4 b = fract(sin(n + float4(113, 114, 170, 171)) * 43758.5453);
    return mix(mix(mix(a.x, a.y, f.x), mix(a.z, a.w, f.x), f.y),
               mix(mix(b.x, b.y, f.x), mix(b.z, b.w, f.x), f.y), f.z);
}

// Material lighting is linear, with exactly one display transfer at the end.
// Existing scene exposure/backdrop and source-alpha composition are preserved.
float3 planetLinear(float3 c) {
    return select(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), c > 0.04045);
}
float3 planetDisplay(float3 c) {
    c = clamp(c, 0.0, 1.0);
    return select(c * 12.92, 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c > 0.0031308);
}
// Bright ice and cloud roll off toward white instead of clipping to a flat patch.
float3 planetShoulder(float3 c) {
    float3 over = max(c - 0.70, 0.0);
    return min(c, 0.70 + over / (1.0 + over * 2.2));
}
float2 planetRotate(float2 p, float angle) {
    float c = cos(angle), s = sin(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Fractal noise with a per-octave footprint fade: an octave whose cells approach one
// pixel is replaced by its mean instead of aliasing, and is not evaluated at all.
float skyFbm(float3 p, float footprint, int octaves) {
    float total = 0.0, amplitude = 0.5, norm = 0.0, frequency = 1.0;
    for (int i = 0; i < octaves; i++) {
        float fade = 1.0 - smoothstep(0.22, 0.55, frequency * footprint);
        float value = fade > 0.001 ? skyNoise(p * frequency + float(i) * 19.19) : 0.5;
        total += amplitude * mix(0.5, value, fade);
        norm += amplitude;
        frequency *= 2.03;
        amplitude *= 0.5;
    }
    return total / norm;
}

float3 skyWarp(float3 q, float footprint) {
    return float3(skyFbm(q + 3.1, footprint, 2), skyFbm(q + 11.7, footprint, 2), skyFbm(q - 6.2, footprint, 2)) - 0.5;
}

// Optical depth of the ring system by radius: a faint inner ring, a dense bright ring,
// a wide division, an outer ring with one narrow gap, and fine grooves when resolved.
float skyRingDensity(float rho, float lod) {
    float inner = smoothstep(1.12, 1.135, rho) * (1.0 - smoothstep(1.24, 1.25, rho)) * 0.22;
    float bright = smoothstep(1.24, 1.255, rho) * (1.0 - smoothstep(1.43, 1.44, rho))
        * (0.80 + 0.20 * skyNoise(float3(rho * 70.0, 1.5, 2.5)));
    float outer = smoothstep(1.465, 1.475, rho) * (1.0 - smoothstep(1.58, 1.59, rho)) * 0.62;
    float gap = (rho - 1.548) * 260.0;
    outer *= 1.0 - 0.8 * exp(-gap * gap);
    float grooves = mix(1.0, 0.78 + 0.22 * skyNoise(float3(rho * 190.0, 4.5, 8.5)), lod);
    return clamp((inner + bright + outer) * grooves, 0.0, 1.0);
}

// Six kinds of world, each modelled on a real one: a living ocean planet, a banded gas
// giant, a fractured ice shell, a molten world, a ringed giant and an ice giant with
// polar aurorae. One sun lights them all from the upper left, so each shows a phase.
fragment float4 skyPlanetFragment(SkyVertexOut in [[stage_in]]) {
    float2 p = (in.uv * 2.0 - 1.0) * in.surface.w;
    float r = length(p);
    float fw = max(fwidth(p.x), 0.0005);
    float edge = max(fwidth(r), 0.002);
    float body = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, r);
    float nz = sqrt(max(0.0, 1.0 - dot(p, p)));
    float3 n = float3(p.x, -p.y, nz);
    float3 light = normalize(float3(-0.60, 0.44, 0.50));
    float ndl = dot(n, light);
    float3 local = float3(planetRotate(n.xy, in.orientation.x), n.z);
    local.xz = planetRotate(local.xz, in.orientation.z);
    // The sun in the planet's own frame, for relief that is sampled rather than differentiated.
    float3 lightLocal = float3(planetRotate(light.xy, in.orientation.x), light.z);
    lightLocal.xz = planetRotate(lightLocal.xz, in.orientation.z);
    float lat = local.y;
    float lod = 1.0 - smoothstep(0.012, 0.065, fw);
    float seed = in.turbulence;
    float3 dark = planetLinear(in.color0.rgb);
    float3 middle = planetLinear(in.color1.rgb);
    float3 pale = planetLinear(in.color2.rgb);

    float3 albedo = dark;
    float3 emission = float3(0.0);
    float specularMask = 0.0, specularPower = 40.0;
    float wrap = 0.06, limbKeep = 1.0;
    float3 air = planetLinear(in.atmosphere.rgb);
    float airStrength = in.atmosphere.w;

    // Surface work is skipped for the transparent corners of the quad. The margin keeps
    // every pixel that is still inside the disc surrounded by evaluated neighbours, so
    // the one screen-space derivative below stays defined where it is visible.
    if (r < 1.0 + edge * 4.0) {
        if (in.family == 0) { // Ocean world: seas, continents, ice caps and weather.
            float k = 1.55;
            float3 q = local * k + seed;
            float3 w = skyWarp(q, fw * k);
            float h = skyFbm(q + w * 0.9, fw * k, 5);
            float sea = 0.535;
            float coast = 0.004 + fw * 1.4; // at least a pixel wide, so coastlines do not stair-step
            float land = smoothstep(sea - coast, sea + coast, h);
            float elevation = clamp((h - sea) / 0.22, 0.0, 1.0);
            float depth = clamp((sea - h) / 0.16, 0.0, 1.0);
            float moisture = skyFbm(q * 2.3 + 41.0, fw * k * 2.3, 3);
            float polar = abs(lat);
            float3 forest = planetLinear(float3(0.07, 0.19, 0.07));
            float3 grass = planetLinear(float3(0.27, 0.34, 0.13));
            float3 desert = planetLinear(float3(0.66, 0.53, 0.32));
            float3 rock = planetLinear(float3(0.37, 0.32, 0.28));
            float3 ice = mix(pale, float3(1.0), 0.35);
            float3 growth = mix(desert, mix(grass, forest, smoothstep(0.50, 0.64, moisture)),
                                smoothstep(0.40, 0.52, moisture + (0.5 - polar) * 0.10));
            float3 ground = mix(growth, rock, smoothstep(0.50, 0.90, elevation));
            ground = mix(ground, ice, smoothstep(0.66, 0.80, polar + elevation * 0.22 + (moisture - 0.5) * 0.18));
            float3 water = mix(mix(middle, dark, 0.45), dark * 0.50, smoothstep(0.0, 0.45, depth));
            float seaIce = smoothstep(0.80, 0.87, polar + (moisture - 0.5) * 0.14);
            water = mix(water, ice, seaIce);
            albedo = mix(water, ground, land);
            // Weather is stretched along latitude and swirled by its own warp field.
            float3 cq = float3(local.x * 3.0, local.y * 4.2, local.z * 3.0) + seed + 57.0;
            float3 cw = float3(skyFbm(cq * 0.5 + 5.2, fw * 2.1, 2), skyFbm(cq * 0.5 + 17.9, fw * 2.1, 2),
                               skyFbm(cq * 0.5 - 9.4, fw * 2.1, 2)) - 0.5;
            float c = skyFbm(cq + cw * 2.2, fw * 4.2, 5) + 0.04 * cos(lat * 9.0);
            float cloud = clamp(smoothstep(0.50, 0.80, c) * (0.45 + in.surface.x), 0.0, 1.0);
            // The same deck sampled a little toward the sun gives lit faces, shaded backs
            // and a shadow cast on the ground, without any screen-space derivative.
            float c2 = skyFbm(cq + lightLocal * float3(3.0, 4.2, 3.0) * 0.030 + cw * 2.2, fw * 4.2, 4) + 0.04 * cos(lat * 9.0);
            float sunward = clamp(smoothstep(0.50, 0.80, c2) * (0.45 + in.surface.x), 0.0, 1.0);
            float relief = clamp((c - c2) * 5.0, -1.0, 1.0);
            albedo *= 1.0 - 0.45 * sunward * (1.0 - cloud);
            float3 white = mix(float3(0.60, 0.63, 0.68), float3(0.90, 0.91, 0.92), 0.5 + 0.5 * relief);
            albedo = mix(albedo, white, cloud * 0.94);
            specularMask = (1.0 - land) * (1.0 - seaIce) * (1.0 - cloud); // sun glint on open water only
            specularPower = 160.0;
            wrap = 0.10;
        } else if (in.family == 1) { // Gas giant: belts, zones, festoons and one long-lived oval.
            float t1 = skyFbm(float3(local.x * 1.6, local.y * 5.0, local.z * 1.6) + seed, fw * 5.0, 4);
            float y = lat + (t1 - 0.5) * 0.085;
            float b1 = skyNoise(float3(y * 7.0 + seed, 3.7, 9.1));
            float b2 = skyNoise(float3(y * 17.0 + seed, 1.3, 4.2));
            float band = smoothstep(0.34, 0.66, b1 * 0.62 + b2 * 0.38);
            float streak = skyFbm(float3(local.x * 2.2, y * 26.0, local.z * 2.2) + seed + 5.0, fw * 26.0, 4);
            float bandEdge = 1.0 - abs(2.0 * band - 1.0);
            float swirl = skyFbm(float3(local.x * 7.0, y * 16.0, local.z * 7.0) + seed + t1 * 3.0, fw * 16.0, 4);
            float tone = clamp(band + (streak - 0.5) * 0.55 + (swirl - 0.5) * 0.95 * bandEdge, 0.0, 1.0);
            albedo = mix(dark * 0.85, middle, smoothstep(0.0, 0.6, tone));
            albedo = mix(albedo, pale, smoothstep(0.55, 1.0, tone) * 0.85);
            albedo = mix(albedo, mix(dark, float3(0.2, 0.2, 0.22), 0.5), smoothstep(0.62, 0.96, abs(lat)) * 0.55);
            float2 stormPoint = float2((local.x - 0.30) * 3.0, (local.y + 0.24) * 7.0);
            float stormRadius = length(stormPoint);
            float facing = smoothstep(0.05, 0.28, local.z);
            float storm = (1.0 - smoothstep(0.62, 1.10, stormRadius)) * facing;
            // A broad oval with a loose interior, not a tight spiral.
            float spiral = 0.5 + 0.5 * sin(stormRadius * 5.0 - atan2(stormPoint.y, stormPoint.x) + swirl * 5.0);
            float3 stormColor = mix(planetLinear(float3(0.62, 0.22, 0.10)), middle, spiral * 0.30)
                * (0.75 + 0.25 * smoothstep(0.0, 0.9, stormRadius));
            albedo = mix(albedo, stormColor, storm * 0.92);
            float collar = (stormRadius - 1.22) * 5.5;
            albedo = mix(albedo, pale, exp(-collar * collar) * facing * 0.45);
            wrap = 0.20;
            limbKeep = 0.55;
            air = planetLinear(float3(0.95, 0.72, 0.46));
            airStrength = 0.10;
        } else if (in.family == 2) { // Ice shell: bright plains, mottled terrain and long great-circle fractures.
            float k = 2.0;
            float3 q = local * k + seed;
            float3 w = skyWarp(q, fw * k);
            float base = skyFbm(q + w, fw * k, 5);
            float wobble = skyNoise(q * 1.7 + 29.0);
            // Nine great-circle fractures. Each is a thin dark line inside a wider rust stain,
            // drawn at least a pixel wide and never embossed.
            float cracks = 0.0, rust = 0.0;
            for (int i = 0; i < 9; i++) {
                float index = float(i);
                float hx = fract(sin(index * 12.9898 + seed * 0.37) * 43758.5453);
                float hy = fract(sin(index * 78.233 + seed * 0.11) * 43758.5453);
                float hz = fract(sin(index * 37.719 + seed * 0.53) * 43758.5453);
                float3 axis = normalize(float3(hx, hy, hz) * 2.0 - 1.0 + 0.0001);
                float d = abs(dot(local, axis) + (wobble - 0.5) * (0.05 + 0.10 * hx));
                float width = max(0.004 + 0.008 * hy, fw * 1.2);
                cracks = max(cracks, (1.0 - smoothstep(width * 0.25, width, d)) * (0.35 + 0.55 * hz));
                rust = max(rust, exp(-d * (26.0 + 30.0 * hy)) * 0.30 * hz);
            }
            float3 plains = mix(middle, mix(pale, float3(1.0), 0.25), smoothstep(0.36, 0.66, base)) * 0.80;
            float chaos = smoothstep(0.52, 0.70, skyFbm(q * 1.3 + 70.0, fw * k * 1.3, 4));
            albedo = mix(plains, mix(middle, dark, 0.50) * 0.85, chaos * 0.60);
            albedo *= 0.86 + 0.28 * skyFbm(q * 6.0 + 13.0, fw * k * 6.0, 3);
            float3 lineae = mix(dark * 0.8, planetLinear(float3(0.42, 0.27, 0.20)), 0.55);
            albedo = mix(albedo, lineae, rust);
            albedo = mix(albedo, lineae * 0.75, cracks);
            specularMask = (0.10 + 0.22 * smoothstep(0.4, 0.7, base)) * (1.0 - cracks);
            specularPower = 70.0;
            air = planetLinear(float3(0.62, 0.86, 0.98));
            airStrength = 0.12;
            wrap = 0.05;
        } else if (in.family == 3) { // Molten world: basalt plates over a glowing fracture network.
            float k = 2.1;
            float3 q = local * k + seed;
            float3 w = skyWarp(q, fw * k);
            float seam = abs(2.0 * skyFbm(q + w * 0.8, fw * k, 4) - 1.0);
            float crack = 1.0 - smoothstep(0.0, max(0.045, fwidth(seam) * 1.1), seam);
            float halo = exp(-seam * 13.0);
            float active = smoothstep(0.40, 0.60, skyFbm(q * 0.7 + 23.0, fw * k * 0.7, 3));
            float grain = skyFbm(q * 5.5 + 5.0, fw * k * 5.5, 4);
            float3 crust = mix(dark * 0.40, middle * 1.15, smoothstep(0.25, 0.75, grain)) * (0.45 + 0.7 * smoothstep(0.0, 0.45, seam));
            float lakes = smoothstep(0.655, 0.70, skyFbm(q * 1.3 + 90.0, fw * k * 1.3, 4)) * active;
            float glow = clamp((crack + halo * 0.40) * (0.25 + 0.75 * active) + lakes * (0.7 + 0.5 * grain), 0.0, 1.5);
            // Cooling lava runs deep red, through the palette's orange, to a pale yellow core.
            float3 hot = mix(planetLinear(float3(0.85, 0.10, 0.02)), pale, smoothstep(0.10, 0.55, glow));
            hot = mix(hot, planetLinear(float3(1.0, 0.86, 0.50)), smoothstep(0.65, 1.2, glow));
            albedo = crust * (1.0 - 0.8 * lakes);
            emission = hot * (glow * in.surface.z * 1.7);
            air = planetLinear(float3(0.95, 0.30, 0.08));
            airStrength = 0.16;
            wrap = 0.04;
        } else if (in.family == 4) { // Ringed giant: quiet pastel belts; the rings are composed below.
            // Rings lie in the equatorial plane, so the belts are laid out around the ring
            // plane's own pole rather than the generic tilt axis.
            float ringAngle = in.orientation.x - 0.30;
            float ringLift = sqrt(1.0 - in.orientation.w * in.orientation.w) / in.orientation.w;
            float3 pole = normalize(float3(ringLift * sin(ringAngle), -ringLift * cos(ringAngle), 1.0));
            float3 east = normalize(float3(pole.y, -pole.x, 0.0));
            float3 girdle = float3(dot(n, east), dot(n, pole), dot(n, cross(pole, east)));
            girdle.xz = planetRotate(girdle.xz, in.orientation.z);
            float t1 = skyFbm(float3(girdle.x * 1.4, girdle.y * 4.0, girdle.z * 1.4) + seed, fw * 4.0, 3);
            float y = girdle.y + (t1 - 0.5) * 0.045;
            float b = 0.5 + 0.5 * sin(y * 19.0 + skyNoise(float3(y * 6.0 + seed, 2.0, 5.0)) * 4.0);
            float b2 = skyNoise(float3(y * 30.0 + seed, 7.0, 1.0));
            float streak = skyFbm(float3(girdle.x * 2.0, y * 30.0, girdle.z * 2.0) + seed + 5.0, fw * 30.0, 3);
            float tone = clamp(b * 0.55 + b2 * 0.30 + (streak - 0.5) * 0.35, 0.0, 1.0);
            albedo = mix(mix(middle, pale, 0.35), pale, tone);
            albedo = mix(albedo, middle * 0.8, (1.0 - smoothstep(0.0, 0.3, tone)) * 0.5);
            albedo = mix(albedo, dark, smoothstep(0.60, 0.97, abs(girdle.y)) * 0.65);
            wrap = 0.20;
            limbKeep = 0.55;
            air = planetLinear(float3(0.95, 0.84, 0.62));
            airStrength = 0.08;
        } else { // Ice giant: deep banded atmosphere, bright streaks and an auroral oval at each pole.
            float t1 = skyFbm(float3(local.x * 1.5, local.y * 4.5, local.z * 1.5) + seed, fw * 4.5, 4);
            float y = lat + (t1 - 0.5) * 0.07;
            float tone = 0.5 + 0.5 * sin(y * 8.5 + t1 * 2.5);
            albedo = mix(dark, middle, 0.18 + 0.62 * tone);
            albedo = mix(albedo, planetLinear(float3(0.42, 0.55, 0.92)), smoothstep(0.55, 1.0, tone) * 0.30);
            float streak = skyFbm(float3(local.x * 3.0, y * 30.0, local.z * 3.0) + seed + 9.0, fw * 30.0, 4);
            float wisps = smoothstep(0.62, 0.78, streak) * smoothstep(0.35, 0.75, skyNoise(float3(y * 4.0 + seed, 8.0, 2.0)));
            albedo = mix(albedo, planetLinear(float3(0.86, 0.88, 1.0)), wisps * (0.25 + in.surface.x));
            float2 spotPoint = float2((local.x + 0.22) * 4.2, (local.y - 0.30) * 7.5);
            float spot = (1.0 - smoothstep(0.6, 1.1, length(spotPoint))) * smoothstep(0.05, 0.28, local.z);
            albedo = mix(albedo, dark * 0.45, spot * 0.75);
            float polar = abs(lat);
            float wobble = skyNoise(float3(local.x * 3.0 + seed, 2.0, local.z * 3.0));
            // A thin bright arc with a fainter skirt below it, continuous around the pole.
            float arc = polar - 0.80 - (wobble - 0.5) * 0.09;
            float oval = exp(-arc * arc * 1764.0) + 0.35 * exp(-(arc + 0.035) * (arc + 0.035) * 196.0);
            float innerDistance = (polar - 0.91) * 30.0;
            float inner = exp(-innerDistance * innerDistance) * 0.35;
            float longitude = atan2(local.z, local.x);
            float curtain = 0.62 + 0.38 * sin(longitude * 5.0 + wobble * 9.0) * sin(longitude * 13.0 - wobble * 5.0);
            float sunlit = smoothstep(-0.1, 0.35, ndl);
            // Aurorae are faint in daylight and carry the night side.
            float aurora = (oval * curtain + inner) * in.surface.z * (0.35 + 1.3 * (1.0 - sunlit));
            float3 auroraColor = mix(pale, planetLinear(float3(0.55, 0.30, 0.95)),
                                     inner / max(oval * curtain + inner, 0.0001) * 0.8);
            emission = auroraColor * (aurora * 1.5);
            wrap = 0.22;
            limbKeep = 0.5;
            air = planetLinear(float3(0.30, 0.62, 0.98));
            airStrength = 0.30;
        }
    }

    // Shared lighting, in linear light, on the true sphere normal. Relief from screen
    // derivatives is not used: a GPU computes them once per 2x2 pixel block, which turned
    // cloud edges into combs and fracture lines into dashes on the first device captures.
    float terminator = smoothstep(-wrap - 0.04, wrap + 0.16, ndl);
    float sun = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0) * terminator;
    // Deep atmospheres darken toward the limb; solid surfaces do not.
    float limbShade = mix(1.0, pow(max(nz, 0.0), 0.6), 1.0 - limbKeep);
    float3 surface = albedo * ((0.018 + sun * 1.30) * limbShade);
    // Low sun reddens the band along the terminator on worlds with air.
    float grazing = (ndl - 0.06) * 7.0;
    float sunset = exp(-grazing * grazing) * clamp(airStrength * 3.0, 0.0, 1.0);
    surface *= mix(float3(1.0), float3(1.0, 0.70, 0.46), sunset * 0.55);
    float3 halfVector = normalize(light + float3(0.0, 0.0, 1.0));
    // A tight core inside a faint wide sheen.
    float facing = max(0.0, dot(n, halfVector));
    float glint = (pow(facing, specularPower) * 0.95 + pow(facing, specularPower * 0.12) * 0.10) * specularMask * terminator;
    surface += float3(1.0, 0.96, 0.88) * glint;
    surface += emission;
    // Air: in-scattered light gathers along the lit limb and reaches a little past the terminator.
    float rim = pow(1.0 - max(0.0, nz), 3.2);
    surface += air * rim * airStrength * (0.10 + 2.3 * smoothstep(-0.30, 0.45, ndl));
    float outsideLight = (p.x * light.x - p.y * light.y) / max(r, 0.0001);
    float haze = exp(-max(0.0, r - 1.0) * 46.0) * (1.0 - body) * clamp(airStrength * 2.6, 0.0, 1.0);
    haze *= (1.0 - smoothstep(1.05, 1.08, r)) * (0.08 + 0.92 * smoothstep(-0.35, 0.5, outsideLight));
    float alpha = max(body, haze);

    if (in.family == 4) {
        float angle = in.orientation.x - 0.30;
        float2 q = planetRotate(p, angle);
        float inclination = in.orientation.w;
        float lift = sqrt(1.0 - inclination * inclination) / inclination;
        float ringRadius = length(float2(q.x, q.y / inclination));
        float density = skyRingDensity(ringRadius, lod);
        float ringZ = -q.y * lift;
        bool front = ringZ > nz || r >= 1.0;
        // The globe's shadow across the rings.
        float3 ringPoint = float3(p.x, -p.y, ringZ);
        float alongLight = dot(-ringPoint, light);
        float closest = length(ringPoint + light * max(0.0, alongLight));
        float lit = alongLight > 0.0 ? smoothstep(0.90, 1.04, closest) : 1.0;
        float3 ringColor = mix(pale, middle, smoothstep(1.2, 1.6, ringRadius) * 0.55 + 0.15) * (0.06 + lit * 1.05);
        // The rings' shadow across the globe: follow the sun ray from the surface to the ring plane.
        float3 planeNormal = float3(lift * sin(angle), -lift * cos(angle), 1.0);
        float reach = -dot(n, planeNormal) / dot(light, planeNormal);
        float shade = reach > 0.0 ? skyRingDensity(length(n + light * reach), lod) : 0.0;
        surface *= 1.0 - 0.82 * shade;
        float3 premultiplied = (body > 0.0 ? surface * body : float3(0.0)) + air * haze * 1.2;
        float opacity = front ? density * 0.92 : 0.0;
        premultiplied = ringColor * opacity + premultiplied * (1.0 - opacity);
        alpha = opacity + alpha * (1.0 - opacity);
        return float4(planetDisplay(planetShoulder(premultiplied / max(alpha, 0.0001))), alpha * in.color0.a);
    }
    float3 premultiplied = (body > 0.0 ? surface * body : float3(0.0)) + air * haze * 1.2;
    return float4(planetDisplay(planetShoulder(premultiplied / max(alpha, 0.0001))), alpha * in.color0.a);
}

fragment float4 skyPlanetTextureFragment(
    SkyVertexOut in [[stage_in]],
    texture2d<float> texture [[texture(0)]]) {
    constexpr sampler samplerState(coord::normalized, address::clamp_to_zero, filter::linear);
    float4 color = texture.sample(samplerState, in.uv);
    float ring = (in.flags & 0x100) != 0
        ? smoothstep(0.08, 0.0, abs(length(float2((in.uv.x - 0.5) / 1.42, (in.uv.y - 0.5) / 0.28)) - 0.48))
        : 0.0;
    return float4(color.rgb + in.color0.rgb * ring * 0.42, max(color.a, ring * 0.65));
}
