// HARFANG(R). Released under GPL/LGPL/Commercial Licence, see licence.txt for details.
// Opaque isotropic subset of ASWF OpenPBR Surface 1.1.2. All directions point away from the surface.
// https://github.com/AcademySoftwareFoundation/OpenPBR/tree/v1.1.2

struct OpenPBRSurface {
	vec3 baseColor;
	float baseWeight;
	float diffuseRoughness;
	float metalness;
	vec3 specularColor;
	float specularWeight;
	float roughness;
	float ior;
};

// Energy-preserving Oren-Nayar (Portsmouth et al., https://arxiv.org/abs/2410.18026).
// The polynomial approximates the angular part of the directional albedo.
float EONAlbedo(float cosine, float A, float B) {
	float q = 1.0 - cosine;
	return A + B * q * (0.0571085289 + q * (0.491881867 + q * (-0.332181442 + q * 0.0714429953)));
}

struct OpenPBRDiffuse {
	float A;
	float B;
	float average;
	float outgoing;
	vec3 multiple;
};

OpenPBRDiffuse PrepareDiffuse(OpenPBRSurface m, float NoV) {
	OpenPBRDiffuse d;
	d.A = 1.0 / (1.0 + (0.5 - 2.0 / (3.0 * PI)) * m.diffuseRoughness);
	d.B = m.diffuseRoughness * d.A;
	d.average = d.A + (2.0 / 3.0 - 28.0 / (15.0 * PI)) * d.B;
	d.outgoing = EONAlbedo(NoV, d.A, d.B);
	d.multiple = m.baseColor * m.baseColor * d.average / (1.0 - m.baseColor * (1.0 - d.average));
	return d;
}

vec3 EON(OpenPBRSurface m, OpenPBRDiffuse d, float NoV, float NoL, float LoV) {
	float s = LoV - NoL * NoV;
	float ratio = s > 0.0 ? s / max(NoL, NoV) : s;
	float missing = (1.0 - d.outgoing) * (1.0 - EONAlbedo(NoL, d.A, d.B)) / max(1.0 - d.average, 1e-6);
	return (m.baseWeight / PI) * (m.baseColor * (d.A + d.B * ratio) + d.multiple * missing);
}

// The weight scales normal-incidence reflectance. Recover the interface IOR in air.
float ModulatedIOR(float ior, float weight) {
	float e = clamp((ior - 1.0) / (ior + 1.0) * sqrt(weight), -0.9999, 0.9999);
	return (1.0 + e) / (1.0 - e);
}

float DielectricFresnel(float cosine, float eta) {
	if (eta == 1.0)
		return 0.0;
	float transmitted2 = eta * eta - (1.0 - cosine * cosine);
	if (transmitted2 <= 0.0)
		return 1.0;
	float t = sqrt(transmitted2);
	float rs = (cosine - t) / (cosine + t);
	float rp = (eta * eta * cosine - t) / (eta * eta * cosine + t);
	return 0.5 * (rs * rs + rp * rp);
}

// F82-tint. The correction peaks at cos(theta) = 1/7 and vanishes at both endpoints.
vec3 MetalFresnel(OpenPBRSurface m, float cosine) {
	vec3 f0 = m.baseWeight * m.baseColor;
	vec3 f82 = f0 + (1.0 - f0) * pow(6.0 / 7.0, 5.0);
	float q = 1.0 - cosine;
	float q5 = q * q * q * q * q;
	vec3 correction = (1.0 - m.specularColor) * f82 * (17.6513846 * cosine * q5 * q);
	return min(m.specularWeight, 1.0) * max(f0 + (1.0 - f0) * q5 - correction, vec3_splat(0.0));
}

// GGX distribution times height-correlated Smith visibility, including 1/(4 NoV NoL).
float OpenPBRGGX(float roughness, float NoH, float NoL, float NoV) {
	float alpha = max(roughness * roughness, 0.0025);
	float a2 = alpha * alpha;
	float f = (1.0 - NoH * NoH) + NoH * NoH * a2;
	float D = a2 / (PI * f * f);
	float v = NoL * sqrt(NoV * NoV * (1.0 - a2) + a2);
	float l = NoV * sqrt(NoL * NoL * (1.0 - a2) + a2);
	return D * 0.5 / max(v + l, 1e-6);
}

vec3 OpenPBRDirect(OpenPBRSurface m, OpenPBRDiffuse d, vec3 N, vec3 V, float NoV, vec3 L, vec3 diffuseLight, vec3 specularLight) {
	float NoL = dot(N, L);
	if (NoL <= 0.0)
		return vec3_splat(0.0);
	vec3 H = normalize(V + L);
	float NoH = clamp(dot(N, H), 0.0, 1.0);
	float VoH = clamp(dot(V, H), 0.0, 1.0);
	float F = DielectricFresnel(VoH, m.ior);
	vec3 reflection = mix(F * m.specularColor, MetalFresnel(m, VoH), m.metalness);
	// Approximate the interface attenuation without tinting the transmitted diffuse light.
	vec3 diffuse = EON(m, d, NoV, NoL, dot(L, V)) * ((1.0 - m.metalness) * (1.0 - F));
	return NoL * (diffuseLight * diffuse + specularLight * reflection * OpenPBRGGX(m.roughness, NoH, NoL, NoV));
}

// Approximate the probe integral with HARFANG's existing GGX split-sum lookup.
vec3 OpenPBRIndirect(OpenPBRSurface m, OpenPBRDiffuse d, float NoV, vec3 irradiance, vec3 radiance, vec2 brdf) {
	float F0 = DielectricFresnel(1.0, m.ior);
	float F = m.ior == 1.0 ? 0.0 : clamp(F0 * brdf.x + brdf.y, 0.0, 1.0);
	vec3 diffuse = m.baseWeight * (m.baseColor * d.outgoing + d.multiple * (1.0 - d.outgoing));
	vec3 metal = m.baseWeight * m.baseColor * brdf.x + brdf.y;
	// Keep the prefiltered white-tint response and approximate the edge correction at the view angle.
	vec3 f0 = m.baseWeight * m.baseColor;
	float weight = min(m.specularWeight, 1.0);
	vec3 schlick = f0 + (1.0 - f0) * pow(1.0 - NoV, 5.0);
	vec3 tinted = max(weight * metal + brdf.x * (MetalFresnel(m, NoV) - weight * schlick), vec3_splat(0.0));
	return irradiance * diffuse * ((1.0 - F) * (1.0 - m.metalness)) + radiance * mix(F * m.specularColor, tinted, m.metalness);
}
