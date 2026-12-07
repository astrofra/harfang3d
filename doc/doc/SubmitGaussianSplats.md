Submit a set of Gaussian model instances with a common global depth sort. Retain the renderer and render data across frames. The function advances `next_view`, preserves target color/depth, and does not call [Frame].

Native splats use premultiplied transparency, test opaque depth when requested, and do not write depth. The caller must order opaque geometry before this call and ordinary transparent geometry after it. Use [SubmitSceneToPipeline] with a [SceneGaussianSplatRenderContext] for scene components and automatic Forward/AAA integration. See [man.GaussianSplatting].
