$input a_position, a_texcoord0, a_color0
$output v_color0, v_texcoord0
#include "../shader/bgfx_shader.sh"
#include "environment.sh"
uniform vec4 u_pointParams;
void main() {
 vec4 center = mul(u_modelViewProj, vec4(a_position, 1.0));
 gl_Position = center;
 gl_Position.xy += a_texcoord0 * u_pointParams.xy * center.w;
 v_texcoord0 = a_texcoord0;
 v_color0 = vec4(a_color0.rgb, a_color0.a * u_pointParams.z);
 v_color0.rgb = GaussianOutputColor(v_color0.rgb);
 if (GaussianHasEnvironment())
  v_color0.rgb = GaussianEnvironment(v_color0.rgb, mul(u_modelView, vec4(a_position, 1.0)).xyz);
}
