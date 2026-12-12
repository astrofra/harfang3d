$input a_position, a_normal, a_texcoord0, i_data0, i_data1, i_data2, i_data3
$output v_uv, v_normal

#include "bgfx_shader.sh"

uniform mat4 uInstanceGroup;

void main() {
	mat4 instance = mtxFromCols(i_data0, i_data1, i_data2, i_data3);
	mat4 world = mul(uInstanceGroup, instance);
	gl_Position = mul(u_viewProj, mul(world, vec4(a_position, 1.0)));
	v_uv = a_texcoord0;

	// Transform the normal using the cofactor matrix for the mesh's nonuniform scale.
	vec3 x = mul(world, vec4(1.0, 0.0, 0.0, 0.0)).xyz;
	vec3 y = mul(world, vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec3 z = mul(world, vec4(0.0, 0.0, 1.0, 0.0)).xyz;
	vec3 normal = a_normal * 2.0 - 1.0;
	v_normal = normalize(normal.x * cross(y, z) + normal.y * cross(z, x) + normal.z * cross(x, y));
}
