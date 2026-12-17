#version 330
uniform float time;
uniform vec2 resolution, origin;
uniform bool is_active;
out vec4 finalColor;

const float PI  = 3.14159265359;
const float TAU = 6.28318530718;

// PALETTE
const vec3  GRAY            = vec3(0.78);
const vec3  COLOR_CENTER    = vec3(0.08, 0.45, 0.65);
const vec3  COLOR_AMPLITUDE = vec3(0.05, 0.25, 0.25);
const vec3  COLOR_OFFSETS   = vec3(0.0, 0.33, 0.67);
const float COLOR_BLEND     = 0.55;

// ANIMATION
const float SPEED     = 0.25;
const vec2  FREQUENCY = vec2(0.85, 0.15);

// EDGE
const float EDGE_WIDTH       = 0.06;
const float EDGE_HIGHLIGHT   = 0.25;
const float EDGE_SHADOW      = 0.15;

void main() {
    vec2 uv = (gl_FragCoord.xy - origin) / resolution;

    float phase = dot(uv, FREQUENCY) - time * SPEED;
    vec3 palette = COLOR_CENTER + COLOR_AMPLITUDE * cos(TAU * (phase + COLOR_OFFSETS));
    vec3 color = mix(GRAY, palette, COLOR_BLEND);

    float highlight = smoothstep(1.0 - EDGE_WIDTH, 1.0, uv.y);
    float shadow = 1.0 - smoothstep(0.0, EDGE_WIDTH, uv.y);
    color += highlight * EDGE_HIGHLIGHT;
    color -= shadow * EDGE_SHADOW;

    if (!is_active) {
        const float desaturation = 0.50;
        const float darken = 0.90;
        float gray = dot(color, vec3(0.2126, 0.7152, 0.0722));
        color = mix(color, vec3(gray), desaturation) * darken;
    }
    finalColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
