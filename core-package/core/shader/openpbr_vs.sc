$input a_position, a_normal, a_texcoord0, a_texcoord1, a_tangent, a_bitangent, a_indices, a_weight
$output vWorldPos, vNormal, vTexCoord0, vTexCoord1, vTangent, vBinormal, vLinearShadowCoord0, vLinearShadowCoord1, vLinearShadowCoord2, vLinearShadowCoord3, vSpotShadowCoord, vProjPos, vPrevProjPos

// HARFANG(R). Released under GPL/LGPL/Commercial Licence, see licence.txt for details.
#include <forward_pipeline.sh>

void main() {
	vec4 position = vec4(a_position, 1.0);
#if ENABLE_SKINNING
	ivec4 bones = ivec4(a_indices * 256.0);
	mat4 model = u_model[bones.x] * a_weight.x + u_model[bones.y] * a_weight.y
		+ u_model[bones.z] * a_weight.z + u_model[bones.w] * a_weight.w;
#else
	mat4 model = u_model[0];
#endif
	vec4 world = mul(model, position);
	gl_Position = mul(u_viewProj, world);

#if DEPTH_ONLY != 1
	vWorldPos = world.xyz;
	// Cofactors transform normals correctly under non-uniform scale.
	vec3 x = mul(model, vec4(1.0, 0.0, 0.0, 0.0)).xyz;
	vec3 y = mul(model, vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	vec3 z = mul(model, vec4(0.0, 0.0, 1.0, 0.0)).xyz;
	vec3 n = a_normal * 2.0 - 1.0;
	vec3 normal = normalize(n.x * cross(y, z) + n.y * cross(z, x) + n.z * cross(x, y));
	vNormal = dot(x, cross(y, z)) < 0.0 ? -normal : normal;
#if USE_NORMAL_MAP
	vTangent = mul(model, vec4(a_tangent * 2.0 - 1.0, 0.0)).xyz;
	vBinormal = mul(model, vec4(a_bitangent * 2.0 - 1.0, 0.0)).xyz;
#endif
#if USE_BASE_COLOR_OPACITY_MAP || USE_OCCLUSION_ROUGHNESS_METALNESS_MAP || USE_NORMAL_MAP || USE_SELF_MAP
	vTexCoord0 = a_texcoord0;
#endif
#if USE_AMBIENT_MAP
	vTexCoord1 = a_texcoord1;
#endif

#if SLOT0_SHADOWS || SLOT1_SHADOWS
	vec4 receiver = vec4(world.xyz + 0.01 * vNormal, 1.0);
#endif
#if SLOT0_SHADOWS
	vLinearShadowCoord0 = mul(uLinearShadowMatrix[0], receiver);
	vLinearShadowCoord1 = mul(uLinearShadowMatrix[1], receiver);
	vLinearShadowCoord2 = mul(uLinearShadowMatrix[2], receiver);
	vLinearShadowCoord3 = mul(uLinearShadowMatrix[3], receiver);
#endif
#if SLOT1_SHADOWS
	vSpotShadowCoord = mul(uSpotShadowMatrix, receiver);
#endif
#if FORWARD_PIPELINE_AAA_PREPASS
#if ENABLE_SKINNING
	mat4 previous = uPreviousModel[bones.x] * a_weight.x + uPreviousModel[bones.y] * a_weight.y
		+ uPreviousModel[bones.z] * a_weight.z + uPreviousModel[bones.w] * a_weight.w;
#else
	mat4 previous = uPreviousModel[0];
#endif
	vProjPos = mul(uViewProjUnjittered, world);
	vPrevProjPos = mul(uPreviousViewProjection, mul(previous, position));
#endif
#endif
}
