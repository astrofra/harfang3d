$input v_color0, v_texcoord0
#include "../shader/bgfx_shader.sh"
void main() {
 if (dot(v_texcoord0, v_texcoord0) > 1.0 || v_color0.a < 1.0 / 255.0) discard;
 // Diagnostic markers are opaque/cutout and deliberately need no transparency sort.
 gl_FragColor = vec4(v_color0.rgb, 1.0);
}
