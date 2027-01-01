#version 330
uniform float time, camera_zoom, seed;
uniform vec2 origin, size;
out vec4 finalColor;

const vec3 RED    = vec3(1.0, 0.08, 0.015);
const vec3 ORANGE = vec3(1.0, 0.42, 0.035);
const vec3 YELLOW = vec3(1.0, 0.92, 0.45);
const float PADDING      = 32.0;
const float RADIUS       = 24.0;
const float DISTORTION   = 10.0;
const float FLAME_HEIGHT = 20.0;
const float NOISE_PERIOD = 256.0;

float hash(vec2 p) {
    vec2 offset = vec2(mod(seed, NOISE_PERIOD), floor(seed / NOISE_PERIOD));
    p = mod(p + offset, NOISE_PERIOD);
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash(i), hash(i + vec2(1, 0)), f.x),
        mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x),
        f.y
    );
}

float sd_box(vec2 position, vec2 half_size, float radius) {
    radius = min(radius, min(half_size.x, half_size.y));
    vec2 offset = abs(position) - half_size + radius;
    return length(max(offset, 0.0)) + min(max(offset.x, offset.y), 0.0) - radius;
}

void main() {
    float zoom = max(camera_zoom, 0.001);
    vec2 b = size * 0.5 / zoom;
    vec2 p = (gl_FragCoord.xy - origin - size * 0.5) / zoom;

    // rounded rectangle
    float d = sd_box(p, b, RADIUS);
    // rise 
    float phase = mod(time * 1.8, NOISE_PERIOD);
    float n = noise(
        p * vec2(0.085, 0.055) - vec2(0.0, phase)
    );
    // distortion 
    float upper = smoothstep(-12.0, 4.0, p.y - b.y);
    d -= (n - 0.5) * DISTORTION;
    d -= upper * n * n * FLAME_HEIGHT;

    // layering 
    float halo = exp(-abs(d) * 0.08);
    float flame = halo * halo;
    float core = flame * flame * halo;

    // fire gradient
    vec3 color = mix(RED, ORANGE, flame);
    color = mix(color, YELLOW, core);

    // fade, so reading text isnt too hard
    vec2 outside = max(abs(p) - b, 0.0);
    float fade = 1.0 - smoothstep(
        PADDING * 0.65,
        PADDING,
        max(outside.x, outside.y)
    );

    float alpha = halo * 0.22 + flame * 0.18 + core * 0.20;
    finalColor = vec4(color, min(alpha, 0.48) * fade);
}