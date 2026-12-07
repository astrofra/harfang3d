Submit a scene and return the next free view ID and pass mapping. See [SubmitSceneToForwardPipeline].

To render Gaussian components, use an overload with a [SceneGaussianSplatRenderContext]. Both classic Forward and Forward AAA support this context. In the AAA overload, pass it after `aaa`, `aaa_config` and `frame`. The high-level AAA call flips temporal history automatically. See [man.GaussianSplatting] for Lua examples and rendering limits.
