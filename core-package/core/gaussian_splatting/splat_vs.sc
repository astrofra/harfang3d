$input a_position
$output v_color0, v_texcoord0

#include "../shader/bgfx_shader.sh"
#include "environment.sh"

SAMPLER2D(s_center, 0);
SAMPLER2D(s_basis, 1);
SAMPLER2D(s_color, 2);
uniform vec4 u_counts; // actual count, padded count, atlas width, atlas height
uniform vec4 u_gsProjection; // inverse projection XX/YY, off-axis X/Y offsets

void main() {
	vec2 atlas = vec2(mod(a_position.z, u_counts.z), floor(a_position.z / u_counts.z));
	vec2 uv = (atlas + vec2(0.5, 0.5)) / u_counts.zw;
	vec4 center = texture2DLod(s_center, uv, 0.0);
	vec4 basis = texture2DLod(s_basis, uv, 0.0);
	v_color0 = texture2DLod(s_color, uv, 0.0);
	// Reconstruct the centre, not each billboard corner. View depth in basis.w
	// avoids the precision loss of unprojecting a depth-buffer value at distance.
	v_color0.rgb = GaussianOutputColor(v_color0.rgb);
	if (GaussianHasEnvironment()) {
		vec3 viewPosition = vec3((center.xy - u_gsProjection.zw) * u_gsProjection.xy * basis.w, basis.w);
		v_color0.rgb = GaussianEnvironment(v_color0.rgb, viewPosition);
	}
	v_texcoord0 = a_position.xy * 3.0;
	// basis.z is the projected center depth, not a constant depth.
	gl_Position = vec4(center.xy + center.zw * v_texcoord0.x + basis.xy * v_texcoord0.y, basis.z, 1.0);
}
