
#version 330
uniform float time, camera_zoom, seed;
uniform vec2 origin, size;
out vec4 finalColor;

const vec3 DARK_COLOR  = vec3(0.60, 0.38, 0.28);
const vec3 LIGHT_COLOR = vec3(0.93, 0.83, 0.65);

const float PADDING       = 48.0;
const float RADIUS        = 12.0;
const float HALO_DECAY    = 0.065;
const float HALO_ALPHA    = 0.14;
const float CORE_DECAY    = 0.24;
const float CORE_ALPHA    = 0.21;
const float FILL_ALPHA    = 0.08;
const float FILL_SOFTNESS = 2.0;
const float FADE_START    = 0.65;
const float MIN_ZOOM      = 0.001;
const float MIN_INTENSITY = 0.85;
const float MAX_INTENSITY = 1.25;

float random_value(float seed_value) {
    return fract(sin(seed_value * 127.1 + 311.7) * 43758.5453);
}

float sd_box(vec2 position, vec2 half_size, float radius) {
    radius = min(radius, min(half_size.x, half_size.y));
    vec2 offset = abs(position) - half_size + radius;
    return length(max(offset, 0.0)) + min(max(offset.x, offset.y), 0.0) - radius;
}

void main() {
    float zoom = max(camera_zoom, MIN_ZOOM);
    vec2 half_size = size * 0.5 / zoom;
    vec2 local_pos = (gl_FragCoord.xy - origin - size * 0.5) / zoom;
    float distance = sd_box(local_pos, half_size, RADIUS);

    float shade = random_value(seed);
    vec3 color = mix(DARK_COLOR, LIGHT_COLOR, shade);
    float intensity = mix(MIN_INTENSITY, MAX_INTENSITY, shade);

    // glow
    float halo = exp(-abs(distance) * HALO_DECAY);
    float core = exp(-abs(distance) * CORE_DECAY);

    // tint
    float fill = 1.0 - smoothstep(-FILL_SOFTNESS, FILL_SOFTNESS, distance);
    float fade = 1.0 - smoothstep(PADDING * FADE_START, PADDING, distance);

    float alpha = halo * HALO_ALPHA + core * CORE_ALPHA + fill * FILL_ALPHA;
    finalColor = vec4(color, alpha * fade * intensity);
}
