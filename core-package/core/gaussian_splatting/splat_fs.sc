$input v_color0, v_texcoord0

#include "../shader/bgfx_shader.sh"
uniform vec4 u_gsFogState; // Z selects linear HDR output

void main() {
	float radius2 = dot(v_texcoord0, v_texcoord0);
	if (radius2 > 9.0)
		discard;
	float falloff = exp(-0.5 * radius2);
	// Gamma reveals the finite 3-sigma support edge in HDR. Bring the tail
	// continuously to zero at that boundary, preserving the centre opacity.
	if (u_gsFogState.z > 0.0)
		falloff = max((falloff - 0.0111089965) / (1.0 - 0.0111089965), 0.0);
	float alpha = min(0.99, v_color0.a * falloff);
	float cutoff = u_gsFogState.z > 0.0 ? 1.0 / 65535.0 : 1.0 / 255.0;
	if (alpha < cutoff)
		discard;
	// The blend state is ONE/INV_SRC_ALPHA: emit premultiplied color.
	gl_FragColor = vec4(v_color0.rgb * alpha, alpha);
}
