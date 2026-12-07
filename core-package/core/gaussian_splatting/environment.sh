#ifndef HG_GAUSSIAN_ENVIRONMENT_SH
#define HG_GAUSSIAN_ENVIRONMENT_SH

uniform vec4 u_gsFogState; // near, inverse range (zero disables)
uniform vec4 u_gsFogColor;
uniform vec4 u_gsPointPosition; // view-space position, inverse radius (zero is unbounded)
uniform vec4 u_gsPointDiffuse; // RGB includes intensity/strength, W enables the prototype

vec3 GaussianEnvironment(vec3 color, vec3 viewPosition) {
	// Splats store baked radiance, not albedo or oriented surface normals.
	// Prototype: an isotropic additive gain tinted by the baked appearance.
	if (u_gsPointDiffuse.w > 0.0) {
		float attenuation = 1.0;
		if (u_gsPointPosition.w > 0.0)
			attenuation = max(1.0 - length(viewPosition - u_gsPointPosition.xyz) * u_gsPointPosition.w, 0.0);
		color += color * max(u_gsPointDiffuse.rgb, vec3_splat(0.0)) * attenuation;
	}
	// Same view-depth convention and linear ramp as classic forward materials.
	if (u_gsFogState.y != 0.0) {
		float fog = clamp((viewPosition.z - u_gsFogState.x) * u_gsFogState.y, 0.0, 1.0);
		color = mix(color, u_gsFogColor.rgb, fog);
	}
	return color;
}
#endif
