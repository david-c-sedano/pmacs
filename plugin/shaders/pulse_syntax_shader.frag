
#version 330
uniform float time, camera_zoom, seed;
uniform vec2 origin, size;
out vec4 finalColor;

const vec3  ENERGY_COLOR = vec3(0.10, 0.35, 1.00);
const vec3  LIGHT_COLOR  = vec3(0.75, 0.95, 1.00);

const float PI               = 3.14159265;
const float TAU              = 6.28318530718;
const float MIN_ZOOM         = 0.001;
const float MIN_INTENSITY    = 0.0001;
const float CORNER_RADIUS    = 24.0;
const float WAVE_RANGE       = 72.0;
const float WARP_FREQUENCY   = 0.1;
const float WARP_SPEED       = 3.0;
const float WARP_AMPLITUDE   = 1.5;
const float BREATH_SPEED     = 2.5;
const float BREATH_AMPLITUDE = 2.0;
const float BORDER_WIDTH     = 1.8;
const float BORDER_STRENGTH  = 0.35;
const float GLOW_WIDTH       = 10.0;
const float GLOW_STRENGTH    = 0.20;
const float WAVE_SPEED       = 0.65;
const float WAVE_WIDTH       = 3.5;
const float WAVE_STRENGTH    = 0.40;
const float AURA_WIDTH       = 12.0;
const float AURA_STRENGTH    = 0.15;
const float FILL_FEATHER     = 4.0;
const float FILL_STRENGTH    = 0.05;
const float MAX_OPACITY      = 0.72;

float hash(uint n) {
    n ^= n >> 16u;
    n *= 0x7feb352du;
    n ^= n >> 15u;
    n *= 0x846ca68bu;
    n ^= n >> 16u;
    return float(n & 0x00ffffffu) / 16777216.0;
}

float sd_box(vec2 position, vec2 half_size, float radius) {
    radius = min(radius, min(half_size.x, half_size.y));
    vec2 offset = abs(position) - half_size + radius;
    return length(max(offset, 0.0)) + min(max(offset.x, offset.y), 0.0) - radius;
}

float band(float distance, float width) {
    float x = distance / width;
    return exp(-x * x);
}

void main() {
    uint s = uint(seed);
    float warp_phase_x = hash(s + 0u) * TAU;
    float warp_phase_y = hash(s + 1u) * TAU;
    float breath_phase = hash(s + 2u) * TAU;
    float wave_phase   = hash(s + 3u);

    float zoom = max(camera_zoom, MIN_ZOOM);
    vec2 half_size = size * 0.5 / zoom;
    vec2 local_pos = (gl_FragCoord.xy - origin - size * 0.5) / zoom;
    float signed_dist = sd_box(local_pos, half_size, CORNER_RADIUS);

    // distortion
    float warp =
        sin(local_pos.x * WARP_FREQUENCY + time * WARP_SPEED + warp_phase_x) +
        sin(local_pos.y * WARP_FREQUENCY - time * WARP_SPEED + warp_phase_y);
    float warped_dist = signed_dist + warp * WARP_AMPLITUDE;

    // boundary
    float breathing = sin(time * BREATH_SPEED + breath_phase) * BREATH_AMPLITUDE;
    float boundary_dist = warped_dist - breathing;
    float border = band(boundary_dist, BORDER_WIDTH) * BORDER_STRENGTH;
    float glow   = band(boundary_dist, GLOW_WIDTH) * GLOW_STRENGTH;

    // wave & aura
    float phase = fract(time * WAVE_SPEED + wave_phase);
    float travel = phase * WAVE_RANGE;
    float fade = sin(phase * PI);
    float wave_dist = warped_dist - travel;
    float wave = band(wave_dist, WAVE_WIDTH) * fade * WAVE_STRENGTH;
    float aura = band(wave_dist, AURA_WIDTH) * fade * AURA_STRENGTH;

    // interior
    float fill = (1.0 - smoothstep(-FILL_FEATHER, 0.0, signed_dist)) * FILL_STRENGTH;

    // color
    float soft = glow + aura + fill;
    float bright = border + wave;
    float intensity = soft + bright;
    vec3 color = (ENERGY_COLOR * soft + LIGHT_COLOR * bright) / max(intensity, MIN_INTENSITY);
    finalColor = vec4(color, min(intensity, MAX_OPACITY));
}

