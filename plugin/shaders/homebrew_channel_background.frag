
#version 330
uniform float time, camera_zoom;
uniform vec2 resolution, origin, camera_target;
uniform bool is_active;
out vec4 finalColor;

// TERRAIN
const float PI = 3.14159265359;
const vec3 WAVE_AMPLITUDES = vec3(0.8, 0.65, 0.35);
const mat3x2 WAVE_FREQUENCIES = mat3x2(
     0.26,  0.15,
    -0.12,  0.23,
     0.55, -0.32
);
const vec3  WAVE_OFFSETS = vec3(0.0, PI / 2.0, 0.0);
const float MAX_HEIGHT = dot(WAVE_AMPLITUDES, vec3(1.0));
const float MAX_SLOPE  = 0.65;

// TERRAIN MATERIAL
const vec3 TERRAIN_COLOR_A = vec3(0.035, 0.26, 0.3);
const vec3 TERRAIN_COLOR_B = vec3(0.16, 0.43, 0.28);
const vec3 SPECULAR_COLOR  = vec3(0.1008, 0.144, 0.1392);
const vec3 RIM_COLOR       = vec3(0.08, 0.18, 0.23);
const vec2 COLOR_FREQUENCY = vec2(0.17, 0.21);
const float AMBIENT_LIGHT  = 0.45;
const float DIFFUSE_LIGHT  = 0.45;
const float SPECULAR_POWER = 36.0;
const float RIM_POWER      = 3.0;

// CAMERA
const float CAMERA_HEIGHT  = 3.4;
const float CAMERA_SPEED   = 1.1;
const float WORLD_SCALE    = 0.008;
const float FOCAL_LENGTH   = 1.65;
const float CAMERA_PITCH   = 0.15;
const float ZOOM_INFLUENCE = 0.12;

// RAYMARCHING
const float FAR_DISTANCE   = 85.0;
const float HIT_EPSILON    = 0.012;
const float RAY_EPSILON    = 0.0001;
const float FOG_DENSITY    = 0.043;
const float FOG_FADE_START = 0.65;
const int   MAX_STEPS      = 64;

// SKY
const vec3 SUN_DIRECTION  = vec3(-0.48, 0.36, 0.8);
const vec3 HORIZON_COLOR  = vec3(0.1, 0.4, 0.5);
const vec3 ZENITH_COLOR   = vec3(0.02, 0.07, 0.1);
const vec3 SUN_HALO_COLOR = vec3(0.1, 0.1, 0.1);
const vec3 SUN_CORE_COLOR = vec3(0.1, 0.2, 0.2);
const float SKY_GRADIENT_START = -0.06;
const float SKY_GRADIENT_END   =  0.65;
const float SUN_HALO_SHARPNESS = 16.0;
const float SUN_CORE_SHARPNESS = 180.0;

vec3 phase(vec2 pos) { return pos * WAVE_FREQUENCIES + WAVE_OFFSETS;  }
float terrain_height(vec2 pos) { return dot(WAVE_AMPLITUDES, sin(phase(pos))); }

vec3 terrain_normal(vec2 pos) {
    vec2 gradient = WAVE_FREQUENCIES * (WAVE_AMPLITUDES * cos(phase(pos)));
    return normalize(vec3(-gradient.x, 1.0, -gradient.y));
}

float trace_terrain(vec3 origin, vec3 direction) {
    if (direction.y >= -RAY_EPSILON) return -1.0;
    float distance = max(0.0, (MAX_HEIGHT - origin.y) / direction.y);
    float approach_rate = MAX_SLOPE * length(direction.xz) - direction.y;

    for (int i=0; i < MAX_STEPS && distance < FAR_DISTANCE; i++) {
        vec3 pos = origin + direction * distance;
        float height = pos.y - terrain_height(pos.xz);
        if (height < HIT_EPSILON) return distance;
        distance += height / approach_rate;
    }
    return -1.0;
}

vec3 shade_terrain(vec3 pos, vec3 direction) {
    vec3 normal = terrain_normal(pos.xz);

    float blend = 0.5 + 0.5 * sin(dot(pos.xz, COLOR_FREQUENCY));
    vec3 color = mix(TERRAIN_COLOR_A, TERRAIN_COLOR_B, blend);

    float diffuse = max(dot(normal, SUN_DIRECTION), 0.0);
    color *= AMBIENT_LIGHT + DIFFUSE_LIGHT * diffuse;

    vec3 halfway = normalize(SUN_DIRECTION - direction);
    float specular = max(dot(normal, halfway), 0.0);
    color += SPECULAR_COLOR * pow(specular, SPECULAR_POWER);

    float facing = clamp(dot(normal, -direction), 0.0, 1.0);
    color += RIM_COLOR * pow(1.0 - facing, RIM_POWER);

    return color;
}

float terrain_visibility(float distance) {
    float fog = exp(-distance * FOG_DENSITY);
    float fade = 1.0 - smoothstep(FAR_DISTANCE * FOG_FADE_START, FAR_DISTANCE, distance);

    return fog * fade;
}

vec3 camera_pos() {
    vec2 pos = camera_target * WORLD_SCALE;
    return vec3(pos.x, CAMERA_HEIGHT, pos.y + time * CAMERA_SPEED);
}

vec3 camera_ray(vec2 centered_pixel) {
    vec2 screen = 2.0 * centered_pixel / resolution.y;
    screen.y -= CAMERA_PITCH;

    float zoom = clamp(camera_zoom, 0.25, 4.0);
    float focal_length = FOCAL_LENGTH * pow(zoom, ZOOM_INFLUENCE);

    return normalize(vec3(screen, focal_length));
}

vec3 sky(vec3 direction) {
    float sunlight = max(dot(direction, SUN_DIRECTION), 0.0);
    float gradient = smoothstep(SKY_GRADIENT_START, SKY_GRADIENT_END, direction.y);

    vec3 color = mix(HORIZON_COLOR, ZENITH_COLOR, gradient);

    color += SUN_HALO_COLOR * pow(sunlight, SUN_HALO_SHARPNESS);
    color += SUN_CORE_COLOR * pow(sunlight, SUN_CORE_SHARPNESS);

    return color;
}

void main() {
    vec2 pixel = gl_FragCoord.xy - origin;
    vec2 centered_pixel = pixel - resolution * 0.5;

    vec3 ray_origin = camera_pos(); 
    vec3 ray_direction = camera_ray(centered_pixel);

    vec3 color = sky(ray_direction);
    float distance = trace_terrain(ray_origin, ray_direction);

    if (distance >= 0.0) {
        vec3 hit = ray_origin + ray_direction * distance;
        vec3 terrain_color = shade_terrain(hit, ray_direction);
        color = mix(color, terrain_color, terrain_visibility(distance));
    }

    if (!is_active) {
        const float desaturation = 0.50;
        const float darken = 0.90;
        float gray = dot(color, vec3(0.2126, 0.7152, 0.0722));
        color = mix(color, vec3(gray), desaturation) * darken;
    }
    finalColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
