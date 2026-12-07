Draw-stage fog and point-light parameters for [SubmitGaussianSplats]. Equal `fog_near` / `fog_far` disable fog. The point-light position is in world space, radius zero is unbounded, and diffuse RGB includes intensity. `point_light_enabled` defaults to false.

`linear_output` defaults to false. Set it for a linear HDR destination to decode the captured sRGB appearance before light/fog/blending. The AAA scene overload sets it automatically and restores the caller's setting afterwards.

Both effects preserve opacity and operate at Gaussian centres. Point lighting is an isotropic gain over baked appearance, without normals, specular response or shadows. Shader compilation with `HG_GSPLAT_POINT_LIGHT = 0` removes this contribution regardless of runtime parameters. See [man.GaussianSplatting].
