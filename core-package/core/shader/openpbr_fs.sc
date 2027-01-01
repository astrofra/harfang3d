$input vWorldPos, vNormal, vTexCoord0, vTexCoord1, vTangent, vBinormal, vLinearShadowCoord0, vLinearShadowCoord1, vLinearShadowCoord2, vLinearShadowCoord3, vSpotShadowCoord, vProjPos, vPrevProjPos

// HARFANG(R). Released under GPL/LGPL/Commercial Licence, see licence.txt for details.
#include <forward_pipeline.sh>
#include "openpbr.sh"

uniform vec4 uOpenPBRBaseColor; // linear base color, geometry opacity
uniform vec4 uOpenPBRBase; // weight, diffuse roughness, metalness, indirect occlusion
uniform vec4 uOpenPBRSpecularColor;
uniform vec4 uOpenPBRSpecular; // weight, roughness, IOR, reserved
uniform vec4 uOpenPBREmission; // linear emission color, luminance in cd/m²

SAMPLER2D(uBaseOpacityMap, 0);
SAMPLER2D(uOcclusionRoughnessMetalnessMap, 1);
SAMPLER2D(uNormalMap, 2);
#if USE_AMBIENT_MAP
SAMPLER2D(uAmbientMap, 6);
uniform vec4 uOpenPBRSurface; // curvature contrast, thin surface scattering
#endif
SAMPLER2D(uSelfMap, 4);

// Fit to assetc's cmft probes with harfang/tests/openpbr_ibl.lua. Only the
// prefiltered environment lookup uses this mapping. Keep material roughness intact.
float OpenPBRProbeLod(float roughness) {
#if BGFX_SHADER_LANGUAGE_GLSL && BGFX_SHADER_LANGUAGE_GLSL < 130
	float side = 256.0; // ESSL 1.00 lacks textureSize. Assume the tutorial probe.
#elif BGFX_SHADER_LANGUAGE_GLSL
	float side = float(textureSize(uRadianceMap, 0).x);
#else
	// bgfx's textureSize wrapper has no cube overload.
	vec2 size;
	uRadianceMap.m_texture.GetDimensions(size.x, size.y);
	float side = size.x;
#endif
	// Up to 256px, each doubling adds a mip. Above that cmft caps the chain
	// at nine levels, but each texel still covers a smaller solid angle.
	side = max(side, 1.0);
	float last = min(8.0, floor(log2(side)));
	float ratio = min(1.0, 256.0 / side);
	float correction = 0.1 * (8.0 - last) + 0.6 * (1.0 - ratio * ratio);
	float lod = last - 0.313 + 1.391 * log2(max(roughness, 0.0001));
	return clamp(lod + correction, 0.0, last);
}

#if SLOT0_SHADOWS || SLOT1_SHADOWS
float OpenPBRShadow(sampler2DShadow map, vec4 coord, float texel, float bias, vec2 jitter) {
	vec3 uv = coord.xyz / coord.w;
	uv.xy += jitter * texel;
	uv.z -= bias;
	float sum = 0.0;
	for (int y = 0; y < 2; ++y)
		for (int x = 0; x < 2; ++x)
			sum += shadow2D(map, uv + vec3((vec2(float(x), float(y)) - 0.5) * texel, 0.0));
	return sum * 0.25;
}
#endif

void main() {
#if DEPTH_ONLY == 1
	gl_FragColor = vec4_splat(0.0);
#else
	vec3 V = normalize(GetT(u_invView) - vWorldPos);
	vec3 N = normalize(vNormal);
	if (dot(N, V) < 0.0)
		N = -N;
#if USE_NORMAL_MAP
	vec3 T = vTangent - N * dot(N, vTangent);
	// Some older meshes have nearly parallel tangents and bitangents. Use the UV
	// orientation to recover the sign, including mirrored islands, before branching.
	vec2 uvX = dFdx(vTexCoord0);
	vec2 uvY = dFdy(vTexCoord0);
	float uvOrientation = uvX.x * uvY.y - uvX.y * uvY.x;
	float surfaceOrientation = dot(N, cross(dFdx(vWorldPos), dFdy(vWorldPos)));
	float handedness = sign(uvOrientation) * sign(surfaceOrientation);
	vec2 xy = texture2D(uNormalMap, vTexCoord0).xy * 2.0 - 1.0;
	if (dot(T, T) > 1e-8) {
		T = normalize(T);
		vec3 B = cross(N, T);
		if (handedness == 0.0)
			handedness = dot(B, vBinormal);
		if (handedness < 0.0)
			B = -B;
		N = normalize(T * xy.x + B * xy.y + N * sqrt(max(1.0 - dot(xy, xy), 0.0)));
	}
#endif

	vec3 orm = vec3(uOpenPBRBase.w, uOpenPBRSpecular.y, uOpenPBRBase.z);
#if USE_OCCLUSION_ROUGHNESS_METALNESS_MAP
	orm = texture2D(uOcclusionRoughnessMetalnessMap, vTexCoord0).rgb;
	orm.r *= uOpenPBRBase.w;
#endif
	orm = clamp(orm, vec3_splat(0.0), vec3_splat(1.0));
#if FORWARD_PIPELINE_AAA_PREPASS
	vec2 velocity = vProjPos.xy / vProjPos.w - vPrevProjPos.xy / vPrevProjPos.w;
	gl_FragData[0] = vec4(mul(u_view, vec4(N, 0.0)).xyz, vProjPos.z);
	gl_FragData[1] = vec4(velocity, orm.g, 0.0);
#else
	vec4 base = uOpenPBRBaseColor;
#if USE_BASE_COLOR_OPACITY_MAP
	vec4 tex = texture2D(uBaseOpacityMap, vTexCoord0);
	base = vec4(sRGB2linear(tex.rgb), base.a * tex.a);
#endif
	OpenPBRSurface m;
	m.baseColor = clamp(base.rgb, vec3_splat(0.0), vec3_splat(1.0));
	m.baseWeight = clamp(uOpenPBRBase.x, 0.0, 1.0);
	m.diffuseRoughness = clamp(uOpenPBRBase.y, 0.0, 1.0);
	m.metalness = orm.b;
	m.specularColor = clamp(uOpenPBRSpecularColor.rgb, vec3_splat(0.0), vec3_splat(1.0));
	m.specularWeight = max(uOpenPBRSpecular.x, 0.0);
	m.roughness = orm.g;
	m.ior = ModulatedIOR(max(uOpenPBRSpecular.z, 1e-4), m.specularWeight);
	float NoV = clamp(dot(N, V), 1e-5, 1.0);
	OpenPBRDiffuse d = PrepareDiffuse(m, NoV);

	float depth = mul(u_view, vec4(vWorldPos, 1.0)).z;
	float visibility = 1.0;
#if SLOT0_SHADOWS || SLOT1_SHADOWS
	vec2 jitter = vec2_splat(0.0);
#if FORWARD_PIPELINE_AAA
	jitter = texture2D(uNoiseMap, mod(gl_FragCoord.xy, vec2_splat(64.0)) / 64.0).xy - 0.5;
#endif
#endif
#if SLOT0_SHADOWS
	if (depth < uLinearShadowSlice.w) {
		vec4 coord = depth < uLinearShadowSlice.x ? vLinearShadowCoord0 :
			(depth < uLinearShadowSlice.y ? vLinearShadowCoord1 : (depth < uLinearShadowSlice.z ? vLinearShadowCoord2 : vLinearShadowCoord3));
		float fade = clamp(4.0 * (uLinearShadowSlice.w - depth) / max(uLinearShadowSlice.w - uLinearShadowSlice.z, 1e-6), 0.0, 1.0);
		visibility = mix(1.0, OpenPBRShadow(uLinearShadowMap, coord, uShadowState.x * 0.5, uShadowState.z, jitter), fade);
	}
#endif
	vec3 color = visibility * OpenPBRDirect(m, d, N, V, NoV, -uLightDir[0].xyz, uLightDiffuse[0].rgb, uLightSpecular[0].rgb);
	for (int i = 1; i < 8; ++i) {
		// Unused light slots have zero diffuse and specular intensity.
		if (dot(abs(uLightDiffuse[i].rgb) + abs(uLightSpecular[i].rgb), vec3_splat(1.0)) == 0.0)
			continue;
		vec3 delta = uLightPos[i].xyz - vWorldPos;
		float dist = length(delta);
		vec3 L = delta / max(dist, 1e-8);
		float a = clamp(1.0 - dist * uLightPos[i].w, 0.0, 1.0);
		float outer = uLightDiffuse[i].w;
		if (outer > 0.0)
			a *= clamp((dot(-L, uLightDir[i].xyz) - outer) / max(uLightDir[i].w - outer, 1e-6), 0.0, 1.0);
#if SLOT1_SHADOWS
		if (i == 1 && vSpotShadowCoord.w > 0.0)
			a *= OpenPBRShadow(uSpotShadowMap, vSpotShadowCoord, uShadowState.y, uShadowState.w, jitter);
#endif
		color += a * OpenPBRDirect(m, d, N, V, NoV, L, uLightDiffuse[i].rgb, uLightSpecular[i].rgb);
	}

	vec3 radiance = textureCubeLod(uRadianceMap, ReprojectProbe(vWorldPos, reflect(-V, N)), OpenPBRProbeLod(m.roughness)).rgb;
#if FORWARD_PIPELINE_AAA
	vec2 uv = gl_FragCoord.xy / uResolution.xy;
	vec3 irradiance = texture2D(uSSIrradianceMap, uv).rgb;
	vec4 ssr = texture2D(uSSRadianceMap, uv);
	radiance = mix(radiance, ssr.rgb, ssr.a);
	float specularScale = uAAAParams[2].x;
#else
	vec3 irradiance = textureCube(uIrradianceMap, ReprojectProbe(vWorldPos, N)).rgb;
	float specularScale = 1.0;
#endif
	// A wrapping sampler must not blend grazing data into normal incidence or the two roughness endpoints.
#if BGFX_SHADER_LANGUAGE_GLSL && BGFX_SHADER_LANGUAGE_GLSL < 130
	vec2 halfTexel = vec2_splat(0.5 / 256.0); // ESSL 1.00 lacks textureSize. Use the bundled core/pbr/brdf.dds.
#else
	vec2 halfTexel = 0.5 / vec2(textureSize(uBrdfMap, 0));
#endif
	// core/pbr/brdf.dds stores roughness from 1 to 0 down the rows (also recorded in B).
	vec2 brdf = texture2D(uBrdfMap, clamp(vec2(NoV, 1.0 - m.roughness), halfTexel, 1.0 - halfTexel)).xy;
#if USE_AMBIENT_MAP
	vec3 surfaceAtlas = texture2D(uAmbientMap, vTexCoord1).rgb;
	orm.r *= surfaceAtlas.r;
#endif
	color += orm.r * OpenPBRIndirect(m, d, NoV, irradiance, uAmbientColor.rgb, radiance, brdf, specularScale);

	// Scene convention for this program: white at 100 cd/m² contributes one linear unit.
	vec3 emission = uOpenPBREmission.rgb * (max(uOpenPBREmission.w, 0.0) * 0.01);
#if USE_SELF_MAP
	emission *= texture2D(uSelfMap, vTexCoord0).rgb;
#endif
	float fog = clamp((depth - uFogState.x) * uFogState.y, 0.0, 1.0);
#if USE_AMBIENT_MAP
	color = OpenPBRBakedSurface(m, color, surfaceAtlas, uOpenPBRSurface.xy, dot(N, -uLightDir[0].xyz), uLightDiffuse[0].rgb, visibility);
#endif
	color = mix(color + emission, uFogColor.rgb, fog);
	gl_FragColor = vec4(ForwardEncodeRGB(max(color, vec3_splat(0.0))), clamp(base.a, 0.0, 1.0));
#endif // color pass
#endif // depth only
}
