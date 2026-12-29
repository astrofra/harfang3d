.title Gaussian Splatting

Gaussian splats represent a captured scene as translucent, oriented 3D ellipsoids. HARFANG renders their projected footprints with a compute projection and global depth sort. Add a [GaussianSplat] component to a [Node] to position a capture alongside ordinary meshes, in either the Forward or Forward AAA pipeline.

[TOC]

## Compile a capture

Use the Asset Compiler to convert Gaussian `.ply`, `.splat` or `.spz` files to native `.hgs` resources. Include the canonical `core/gaussian_splatting` shaders in the project and compile them for the target graphics API. Runtime applications load **compiled** assets only.

```sh
assetc -api MTL -platform osx resources resources_compiled
```

For Windows/D3D11, use `-api DX11 -platform windows`. Source formats, storage precision, SH degree, point-count limits and metadata are described in [man.AssetCompiler]. Ordinary mesh PLY files are not Gaussian captures.

The asset's `.meta` file can select uniform reduction or the external `gauss_simplify` tool. HARFANG uses the Astrofra fork with appearance ranking and projected coverage fitting enabled. Merge selection considers covariance shape and orientation, opacity, projected area and all retained SH coefficients. Merged opacity and scale are fitted to reduce changes in coverage. The tool runs offline beside `gsplatc`; it is not linked into the renderer.

In Studio, **Max splats = 0** retains every source splat and bypasses reduction, even when **GaussSimplify** is selected. The selected method is preserved for a later positive budget. The same applies to a zero or omitted `max-count` in metadata or `--max-count` on the `gsplatc` command line. Normalization, pre-transforms, SH degree and storage settings still apply. The native count and memory limits remain in force.

Reduction is lossy: compare silhouettes, thin details and view-dependent appearance at the intended viewing distances. A hard point budget can still remove visible detail; increasing it is preferable to accepting blurred silhouettes or holes. Keep the original SH degree while judging count reduction. Existing `gauss-simplify` metadata uses the new method automatically after updating the toolchain and recooking; AssetC tracks the reducer binary in its cache.

## Orient a capture

Gaussian PLY and binary `.splat` imports default to right/down/forward (RDF). The importer rotates the capture 180° around X to reach right/up/back (RUB). SPZ preserves its stored axes.

Binary `.splat` files carry no axis metadata. In Studio, select the source in the Project browser and check **Source axes**. Keep **Y down (RDF)** for the Houseplant tutorial. Choose **Y up (RUB)** for a file already in HARFANG coordinates, then click **Apply Gaussian import**. This saves `"splat-axes": "rub"` in the default import profile.

If you previously corrected a Y-down `.splat` by hand, recompile it and remove that extra half-turn from the import settings, node or script. Existing HGS2 assets keep their orientation until rebuilt.

Use `pre-translate` (XYZ), `pre-rotate` (XYZ degrees, YXZ Euler order) and positive uniform `pre-scale` for additional placement adjustments. Studio exposes these fields in the Gaussian asset inspector. Rotation updates the covariance and SH appearance as well as positions. Node transforms apply afterwards.

## Add a scene component

Load the asset once into [PipelineResources]. Components can share that reference while retaining independent transforms, enabled states and opacity.

```lua
hg.AddAssetsFolder("resources_compiled")
local resources = hg.PipelineResources()
local scene = hg.Scene()
local asset = hg.LoadGaussianSplatAssetFromAssets("captures/plant.hgs", resources)

local plant = scene:CreateNode("Plant")
plant:SetTransform(scene:CreateTransform(hg.Vec3(0, 0, 0)))
plant:SetGaussianSplat(scene:CreateGaussianSplat(asset))
plant:GetGaussianSplat():SetOpacity(0.8)
```

The world transform includes the node's parents. Native Gaussians support translation, rotation and **positive uniform world scale**. Nonuniform scale, shear and reflections are rejected. Lua rotation angles are radians; serialized scene rotations and cooking metadata use degrees. Scenes store asset paths, not copies of the Gaussian data. Selection and framing use bounding boxes.

## Draw with Forward or Forward AAA

Keep one [SceneGaussianSplatRenderContext] per camera/rendering consumer. Pass it to [SubmitSceneToPipeline]; the overload without a Gaussian context does not draw the components.

```lua
local pipeline = hg.CreateForwardPipeline()
local gaussians = hg.CreateSceneGaussianSplatRenderContextFromAssets("core/gaussian_splatting")

-- Each frame, after editing transforms:
scene:Update(dt)
local next_view, passes = hg.SubmitSceneToPipeline(0, scene, viewport, view_state,
    pipeline, resources, gaussians)
hg.ImGuiEndFrame(next_view) -- if ImGui is in use
hg.Frame()
```

For AAA, create and retain the AAA pipeline too, then use its Gaussian overload:

```lua
local aaa_config = hg.ForwardPipelineAAAConfig()
local aaa = hg.CreateForwardPipelineAAAFromAssets("core", aaa_config, hg.BR_Half, hg.BR_Half)
local frame_index = 0

-- Each frame:
scene:Update(dt)
local next_view, passes = hg.SubmitSceneToPipeline(0, scene, viewport, view_state,
    pipeline, resources, aaa, aaa_config, frame_index, gaussians)
frame_index = frame_index + 1
hg.Frame()
```

AAA requires the complete compiled core package, including its post-processing shaders and noise textures. This high-level call flips the AAA history automatically. The C++/low-level [SubmitSceneToForwardPipeline] overload instead expects prepared render data and an explicit `aaa.Flip(view_state)` after submission. C++ also provides an overload with explicit render-buffer width and height.

Both pipelines draw **opaque meshes → Gaussian stage → transparent meshes**. All retained Gaussian nodes share one depth sort, so overlapping captures can blend together. Opaque meshes supply depth occlusion. Native splats test depth without writing it; transparent meshes are drawn afterwards and are not interleaved into the Gaussian sort.

In AAA, splats draw into the same HDR/depth target as meshes using the same TAA jitter. Captured RGB appearance is decoded from sRGB before blending. Exposure, gamma, tone mapping and bloom then process the combined image. The finite Gaussian footprint tapers to zero in HDR, with a lower alpha cutoff to avoid edges exposed by gamma correction. Consequently, AAA need not reproduce classic Forward's brightness exactly.

Gaussians do **not** fill the opaque normal, linear-depth or velocity attribute buffers. They have no surface normals, shadow casting/receiving or specular material response. SSR, SSGI, depth of field, motion blur and temporal reprojection therefore have no dedicated Gaussian geometry or motion data and can use the background mesh's attributes. For moving captures or troublesome temporal trails, reduce these effects; `temporal_aa_weight = 1` uses the current frame. The Points preview also does not supply these attributes.

Before shutting down rendering, destroy the Gaussian context, the optional AAA pipeline, the resources and the forward pipeline:

```lua
hg.DestroySceneGaussianSplatRenderContext(gaussians)
hg.DestroyForwardPipelineAAA(aaa) -- if created
resources:DestroyAll()
hg.DestroyForwardPipeline(pipeline)
```

## Fog and the main point light

Fog uses `scene.environment.fog_near`, `fog_far` and `fog_color`, evaluated at each Gaussian centre in view space. Equal near/far distances disable fog. Its linear ramp matches the forward convention and leaves opacity unchanged.

The enabled point light with the **highest numerical priority** supplies additional lighting. Equal priorities choose the lowest node index. Selection includes lights outside the ordinary forward light slots. The contribution uses the light's world position, diffuse color, diffuse intensity and radius; radius zero means unlimited range. It adds distance-attenuated light tinted by the baked appearance. It does not remove captured lighting or implement physically based relighting. Fog is applied afterwards.

The shader source has one manual lighting switch in `core/gaussian_splatting/environment.sh`:

```c
#define HG_GSPLAT_POINT_LIGHT 1
```

Set it to `0` and recompile the project's assets to exclude point-light uniforms, attenuation and light contribution from both native and preview vertex shaders. The switch leaves fog and HDR conversion available. There is no lighting enable/gain control in Studio: edit the selected scene light's diffuse intensity instead. Rebuild/distribute the compiled shaders after changing the define; changing source alone cannot affect an already loaded shader.

The programmatic context retains `scene_point_light` and `point_light_strength` for compatibility and custom renderers. They cannot enable shader code compiled out by the define. CPU light selection and uniform setup still exist when the define is zero; it removes the GPU lighting work, not the C++ scene code. Fog/light changes do not invalidate the projection/sort cache. AAA's projection jitter normally does.

## Studio and point preview

Add **Gaussian Splat** in a node's component inspector or through **Scene / Add / Gaussian Splat…**. The **GSplat settings** viewport button opens its settings below the button, like **View Settings**. Both **Forward** and **Forward AAA** support Gaussian components.

The panel provides native/point display, per-node frustum culling, scene fog, bounding boxes, point size and an explicit preview budget. It reports retained/culled node counts, retained source splats and the selected point light. These viewport preferences are stored in `.editor`; old lighting-enable/gain preferences are ignored.

**Points (debug)** is an opt-in reduced point cloud built with meshoptimizer and static camera-facing colored quads. It shows DC color, opaque circular cutouts and depth writes. It does not reproduce Gaussian covariances, higher-order SH or translucent blending. The budget is an upper target per shared asset; apply it to rebuild the preview. Native rendering never falls back to points silently.

Studio's grid stays in the opaque stage, so Gaussian opacity and transparent geometry cover it. In AAA its display color and fractional line coverage are decoded for the linear HDR target, with exposure compensation. This avoids gamma-brightened lines while preserving occlusion. Tone mapping, temporal filtering and other post-processing can still produce small differences from classic Forward.

## Culling, budgets and diagnostics

Frustum culling rejects whole nodes using conservative transformed bounds plus the projected footprint margin. It is not per-splat occlusion culling or native LOD. Shared assets save model storage, but every retained instance contributes its full count to projection, sorting and the aggregate splat budget.

Native rendering requires compute support and a perspective camera. Orthographic editing is available through Points. Unsupported cameras/transforms, missing compiled shaders/assets and exceeded budgets produce diagnostics instead of an automatic approximation. Inspect `gaussians.result.ok`, `message`, `count`, `dispatches`, `draw_view` and `gpu_bytes`, and the context's retained/candidate/culled counters. C++ also exposes per-node `diagnostics`.

The scene pipeline reserves views for its remaining passes before submitting Gaussians. Use the returned first-free view ID for subsequent drawing. Keep contexts independent across cameras and call [Frame] only after submitting all consumers.

For direct rendering outside a scene, [SubmitGaussianSplats] accepts model instances and retained renderer/render-data handles. Set `settings.environment.linear_output = true` only for a linear HDR destination; the AAA scene overload manages this automatically.
