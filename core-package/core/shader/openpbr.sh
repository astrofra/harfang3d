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

vec3 MetalF82Tint(OpenPBRSurface m, vec3 f0) {
	vec3 f82 = f0 + (1.0 - f0) * pow(6.0 / 7.0, 5.0);
	return (1.0 - m.specularColor) * f82;
}

// F82-tint. The correction peaks at cos(theta) = 1/7 and vanishes at both endpoints.
vec3 MetalFresnel(OpenPBRSurface m, float cosine) {
	vec3 f0 = m.baseWeight * m.baseColor;
	float q = 1.0 - cosine;
	float q5 = q * q * q * q * q;
	vec3 correction = MetalF82Tint(m, f0) * (17.6513846 * cosine * q5 * q);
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

// Additional GGX bounces, Fdez-Aguera (2019), eq. 14. The split-sum LUT
// already gives the single-scatter escape probability A+B for a white mirror.
// https://jcgt.org/published/0008/01/03/
vec3 OpenPBRGGXMultiple(vec3 first, vec3 averageFresnel, float missing) {
	vec3 recycled = missing * clamp(averageFresnel, vec3_splat(0.0), vec3_splat(1.0));
	return first * recycled / max(1.0 - recycled, vec3_splat(1e-5));
}

vec3 OpenPBRIndirect(OpenPBRSurface m, OpenPBRDiffuse d, float NoV, vec3 irradiance, vec3 ambient, vec3 radiance, vec2 brdf, float specularScale) {
	float missing = clamp(1.0 - brdf.x - brdf.y, 0.0, 1.0);
	float F0 = DielectricFresnel(1.0, m.ior);
	float F = m.ior == 1.0 ? 0.0 : clamp(F0 * brdf.x + brdf.y, 0.0, 1.0);
	float dielectricMS = OpenPBRGGXMultiple(vec3_splat(F), vec3_splat(F0 + (1.0 - F0) / 21.0), missing).x;
	// Attenuate the substrate by the full untinted reflection, including later bounces.
	vec3 diffuse = m.baseWeight * (m.baseColor * d.outgoing + d.multiple * (1.0 - d.outgoing));
	diffuse *= max(1.0 - F - dielectricMS, 0.0) * (1.0 - m.metalness);

	// Keep the prefiltered white-tint response and approximate the edge correction at the view angle.
	vec3 f0 = m.baseWeight * m.baseColor;
	vec3 metal = f0 * brdf.x + brdf.y;
	float weight = min(m.specularWeight, 1.0);
	vec3 schlick = f0 + (1.0 - f0) * pow(1.0 - NoV, 5.0);
	vec3 tinted = max(weight * metal + brdf.x * (MetalFresnel(m, NoV) - weight * schlick), vec3_splat(0.0));
	// Cosine average of Schlick plus F82-tint before clipping. The average
	// of c*(1-c)^6 is 2*integral(c^2*(1-c)^6, 0..1) = 1/126.
	vec3 average = f0 + (1.0 - f0) / 21.0 - MetalF82Tint(m, f0) * (17.6513846 / 126.0);
	vec3 metalMS = OpenPBRGGXMultiple(tinted, weight * average, missing);

	// The broad return uses cosine-weighted irradiance. Ambient remains diffuse-only.
	vec3 first = mix(F * m.specularColor, tinted, m.metalness);
	vec3 multiple = mix(dielectricMS * m.specularColor, metalMS, m.metalness);
	return (irradiance + ambient) * diffuse + specularScale * (radiance * first + irradiance * multiple);
}

#if USE_AMBIENT_MAP
// Optional stylized response to the atlas from surface_baker. The signed
// curvature is neutral at byte 128. Thin non-metals wrap the directional
// light around exposed edges, including the side facing away from the sun.
vec3 OpenPBRBakedSurface(OpenPBRSurface m, vec3 color, vec3 atlas, vec2 strength, float NoL, vec3 sun, float visibility) {
	float curvature = clamp((atlas.g - 128.0 / 255.0) * 2.0, -1.0, 1.0);
	float thin = 1.0 - smoothstep(0.0, 1.0, atlas.b);
	float wrap = clamp(0.55 - 0.5 * NoL, 0.0, 1.0);
	float transmission = thin * wrap * (0.25 + 0.75 * max(curvature, 0.0));
	vec3 scatter = m.baseWeight * m.baseColor * (1.0 - m.metalness) * sun;
	scatter *= transmission * atlas.r * mix(0.35, 1.0, visibility);
	return color * (1.0 + strength.x * curvature) + strength.y * scatter;
}
#endif
