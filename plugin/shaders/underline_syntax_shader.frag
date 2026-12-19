
#version 330
uniform float time, camera_zoom, seed;
uniform vec2 origin, size;
out vec4 finalColor;

const vec3 GLOW_COLOR  = vec3(0.60, 0.25, 0.95);
const vec3 LINE_COLOR  = vec3(0.90, 0.65, 1.00);
const vec3 SHINE_COLOR = vec3(1.00, 0.95, 1.00);
const float LINE_INSET      = 2.0;
const float LINE_OFFSET     = 2.0;
const float LINE_THICKNESS  = 1.2;
const float GLOW_RADIUS     = 4.0;
const float SHINE_SPEED     = 0.65;
const float SHINE_WIDTH     = 0.14;
const float PULSE_SPEED     = 2.0;
const float LINE_INTENSITY  = 0.75;
const float GLOW_INTENSITY  = 0.28;
const float SHINE_INTENSITY = 0.85;

float hash(float value) {
    return fract(sin(value * 127.1) * 43758.5453);
}

float gaussian(float distance, float width) {
    float normalized = distance / width;
    return exp(-normalized * normalized);
}

float segment_distance(vec2 point, vec2 start, vec2 end) {
    vec2 offset = point - start;
    vec2 segment = end - start;
    float projection = clamp(
        dot(offset, segment) / max(dot(segment, segment), 0.0001),
        0.0, 1.0
    );
    return length(offset - segment * projection);
}

void main() {
    float zoom = max(camera_zoom, 0.001);
    vec2 local_size = size / zoom;
    vec2 local_pos = (gl_FragCoord.xy - origin) / zoom;

    // underline
    float inset = min(LINE_INSET, local_size.x * 0.25);
    vec2 line_start = vec2(inset, LINE_OFFSET);
    vec2 line_end = vec2(local_size.x - inset, LINE_OFFSET);
    float distance = segment_distance(local_pos, line_start, line_end);
    float line_mask = gaussian(distance, LINE_THICKNESS);
    float glow_mask = gaussian(distance, GLOW_RADIUS);

    // ambient shine 
    float phase_offset = hash(seed);
    float line_progress = clamp(
        (local_pos.x - line_start.x) /
        max(line_end.x - line_start.x, 0.001),
        0.0, 1.0
    );
    float shine_progress = fract(time * SHINE_SPEED + phase_offset);
    float shine_center = mix(-0.3, 1.3, shine_progress);
    float shine_mask = gaussian(
        line_progress - shine_center,
        SHINE_WIDTH
    );

    float line = line_mask * LINE_INTENSITY;
    float glow = glow_mask * GLOW_INTENSITY;
    float shine = line_mask * shine_mask * SHINE_INTENSITY;
    vec3 color = GLOW_COLOR * glow + LINE_COLOR * line + SHINE_COLOR * shine;
    float intensity = line + glow + shine;
    color /= max(intensity, 0.0001);
    finalColor = vec4(color, clamp(intensity, 0.0, 1.0));
}

