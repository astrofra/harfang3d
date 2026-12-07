Submit a scene to a forward pipeline.

See [PrepareSceneForwardPipelineCommonRenderData] and [PrepareSceneForwardPipelineViewDependentRenderData] if you need to render the same scene from different points of view.

Gaussian overloads accept a [SceneGaussianSplatRenderContext]. They insert a globally sorted Gaussian stage between opaque and transparent geometry. The AAA variants use the jittered projection and linear HDR target before post-processing. Prepare render data first; after a low-level AAA submission call `aaa.Flip(view_state)`. [SubmitSceneToPipeline] performs these steps for a single camera. See [man.GaussianSplatting].
