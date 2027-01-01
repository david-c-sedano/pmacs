#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    float d = texture(texture0, fragTexCoord).a - 0.5;
    float aa = max(fwidth(d) * 0.5, 0.0001);
    float coverage = smoothstep(-aa, aa, d);
    vec4 color = fragColor * colDiffuse;
    finalColor = vec4(color.rgb, color.a * coverage);
}