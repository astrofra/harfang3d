$input v_uv, v_normal

#include "bgfx_shader.sh"

SAMPLER2D(uFishColor, 0);

void main() {
	vec3 albedo = texture2D(uFishColor, v_uv).rgb;
	float diffuse = max(dot(normalize(v_normal), normalize(vec3(-0.4, 0.8, -0.5))), 0.0);
	gl_FragColor = vec4(albedo * (0.45 + 0.55 * diffuse), 1.0);
}
