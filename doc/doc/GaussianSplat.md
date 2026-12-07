A scene component referencing a shared compiled Gaussian asset in [PipelineResources]. Add it to a [Node] with a Transform. Its world transform includes parents; native rendering accepts rotation, translation and positive uniform scale. Opacity and enabled state belong to each component.

Create it with [Scene_CreateGaussianSplat] and submit the scene with a [SceneGaussianSplatRenderContext]. Both Forward and Forward AAA provide context-aware overloads. See [man.GaussianSplatting].
