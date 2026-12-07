#ifndef HG_GAUSSIAN_ENVIRONMENT_SH
#define HG_GAUSSIAN_ENVIRONMENT_SH

// Set to 0 and recompile assets to remove point-light shader instructions.
#define HG_GSPLAT_POINT_LIGHT 1

uniform vec4 u_gsFogState; // near, inverse range (zero disables), linear HDR output
uniform vec4 u_gsFogColor;
#if HG_GSPLAT_POINT_LIGHT
uniform vec4 u_gsPointPosition; // view-space position, inverse radius (zero is unbounded)
uniform vec4 u_gsPointDiffuse; // RGB includes intensity/strength, W enables this light
#endif

vec3 GaussianOutputColor(vec3 color) {
	// Captured SH appearance is display-referred. Decode before HDR blending;
	// scene fog and light colors already use the pipeline's linear convention.
	if (u_gsFogState.z > 0.0) {
		color = max(color, vec3_splat(0.0));
		return mix(color / 12.92, pow((color + 0.055) / 1.055, vec3_splat(2.4)), step(vec3_splat(0.04045), color));
	}
	return color;
}

bool GaussianHasEnvironment() {
	bool enabled = u_gsFogState.y != 0.0;
#if HG_GSPLAT_POINT_LIGHT
	enabled = enabled || u_gsPointDiffuse.w > 0.0;
#endif
	return enabled;
}

vec3 GaussianEnvironment(vec3 color, vec3 viewPosition) {
	// Splats store baked radiance, not albedo or oriented surface normals.
	// Isotropic additive gain tinted by the baked appearance.
#if HG_GSPLAT_POINT_LIGHT
	if (u_gsPointDiffuse.w > 0.0) {
		float attenuation = 1.0;
		if (u_gsPointPosition.w > 0.0)
			attenuation = max(1.0 - length(viewPosition - u_gsPointPosition.xyz) * u_gsPointPosition.w, 0.0);
		color += color * max(u_gsPointDiffuse.rgb, vec3_splat(0.0)) * attenuation;
	}
#endif
	// Same view-depth convention and linear ramp as classic forward materials.
	if (u_gsFogState.y != 0.0) {
		float fog = clamp((viewPosition.z - u_gsFogState.x) * u_gsFogState.y, 0.0, 1.0);
		color = mix(color, u_gsFogColor.rgb, fog);
	}
	return color;
}
#endif
