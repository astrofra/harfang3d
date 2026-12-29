# Gaussian scene component and Studio integration

**Current implementation:** see the [Gaussian Splatting manual](../doc/doc/man.GaussianSplatting.md).
Forward AAA is now supported; Studio lighting enable/gain controls have been replaced by
a shader compile-time switch and ordinary scene light intensity. The report below records
the earlier implementation stage.


Date: 2026-12-07. Branch: `gsplat-editor` in both `harfang3d` and the sibling `harfang3d-studio` repository.

This implements the classic-forward baseline of [the scene/Studio proposal](SPECS_GAUSSIAN_SPLATTING_STUDIO_SCENE_COMPONENT.md). It reuses the native C++ Gaussian renderer and adds a persistent scene component, shared resources, conservative node culling and an explicit point preview. AAA remains outside this delivery.

The runnable [Lua scene tutorial](../tutorials/GAUSSIAN_SPLATTING_SCENE.md) demonstrates this API with shared Houseplant assets, hierarchy, opaque meshes, culling and point preview. It ships alongside the original standalone Gaussian tutorial.

The [environment prototype](GSPLAT_ENVIRONMENT_PROTOTYPE.md) adds scene fog and the highest-priority enabled point light to the native and point-preview draws, with Studio comparison controls.

## Runtime

`Scene::CreateGaussianSplat` creates a component with an asset reference, opacity and enabled flag. `Node::SetGaussianSplat`, `GetGaussianSplat`, `HasGaussianSplat` and `RemoveGaussianSplat` follow the existing component API. Node transforms, including parent transforms, drive the instance. Positive uniform world scale is required by native rendering; unsupported transforms are reported per node. A node can carry both Object and GaussianSplat components.

`PipelineResources::gaussian_splats` caches HGS assets by compiled name. The cache owns shared storage; removing/replacing an entry does not invalidate borrowed storage. Queued scene loading uses the existing model-load flag and includes Gaussian assets in resource-queue accounting. Missing assets preserve their references for later reload. Reload prepares a replacement before publishing it; failure preserves the previous resource.

Keep one `SceneGaussianSplatRenderContext` per camera/rendering consumer. The new forward overload inserts one shared submission between opaque and transparent geometry. All retained instances participate in the native global sort. The stage preserves the target's color and opaque depth, and reserves room for the following transparent view. It never advances the frame. The original overload remains available and warns if a scene contains Gaussian components without a supplied context.

```cpp
#include <engine/scene_gaussian_splat.h>
#include <engine/scene_forward_pipeline.h>

// After renderer initialization and mounting compiled assets:
auto gs = hg::CreateSceneGaussianSplatRenderContextFromAssets("core/gaussian_splatting");
const auto asset = hg::LoadGaussianSplatAssetFromAssets("cloud.hgs", resources);
auto node = scene.CreateNode("Cloud");
node.SetTransform(scene.CreateTransform());
node.SetGaussianSplat(scene.CreateGaussianSplat(asset));

// During rendering, after scene.Update(...):
hg::SceneForwardPipelinePassViewId passes;
hg::SubmitSceneToPipeline(view_id, scene, rect, view_state, pipeline, resources, passes, gs, framebuffer);
// Inspect gs.result, gs.diagnostics and its node/splat counters.

// Before RenderShutdown:
hg::DestroySceneGaussianSplatRenderContext(gs);
resources.DestroyAll();
```

The generated bindings expose the component, asset-loading functions, context/settings/counters and matching `SubmitSceneToPipeline` overload. Lua returns the next view ID and pass IDs; the context argument follows the resources argument. [The runnable Lua GPU probe](../harfang/tests/gaussian_scene_probe.lua) exercises that API with meshes and multiple clouds.

JSON appends a sixth component slot and a `gaussian_splats` table. Binary output is version **12**; versions **10, 11 and 12** remain readable. Older binaries cannot read newly saved v12 scenes. Duplication and Studio undo/redo use the existing serialization machinery. Component collection, scene clear, node enumeration and scene/node bounds include Gaussians.

## Culling and preview

CPU culling tests the transformed center AABB in homogeneous clip space. Side planes are expanded by `3 * sqrt(2) * max_pixel_radius + 1` pixels in native mode, matching the native shader's bounded projected footprint. Near/far tests use the renderer's depth convention. Invalid numerical bounds are retained conservatively. This is whole-instance frustum rejection; it does not implement occlusion culling, streaming or per-splat LOD. Large bounds can legitimately reduce its effectiveness.

Editor selection/framing uses a separate conservative support box: each center is expanded by three times the largest local Gaussian scale before union. That box is a picking proxy, not an exact alpha-aware surface hit.

`GSDM_Points` uses colored camera-facing quads with a circular cutout and depth writes. It is an opaque debug approximation: DC color only, no Gaussian covariance, SH shading or translucent sorting. Opacity acts as a cutout threshold in this mode. The default preview budget is 30,000 points per asset, capped at 100,000, with a configurable pixel radius.

The implementation calls the **existing pinned meshoptimizer v0.17 position-only point simplifier**, then expands the selected points into static billboard geometry. It does not simplify billboard triangles. The wider meshoptimizer upgrade remains a separate change; color-aware simplification and native Gaussian LOD are not included.

Bounds are computed during bounded HGS loading. Native GPU upload and debug geometry creation are lazy. Compute programs are initialized only when native mode is first submitted; points can be used without creating the native renderer. Preview geometry is cached at the last requested budget per asset. Changing budgets between documents sharing an asset can rebuild that preview. Generation currently performs a one-time CPU decode/simplification on first use or budget change, so large inputs can cause an editing pause. Offline preview sidecars and a multi-budget cache are follow-up optimizations, not prerequisites for this baseline.

## Studio

- Add **Gaussian Splat** to existing nodes through Add Component, or create one through **Scene / Add / Gaussian Splat…**. A Transform is supplied when needed.
- Import `.splat`, `.spz` or Gaussian `.ply` sources by selecting the source in the Project browser and pressing **Apply Gaussian import** in its inspector. Metadata controls count, SH degree, normalization and storage; AssetC produces `.hgs`. Import remains opt-in, especially for ordinary PLY files. Existing profiles are preserved.
- The component inspector exposes asset selection/drop, enabled state, opacity, loaded/source counts, SH degree, reload and errors. Uniform local scaling uses one control. Parent transforms are validated at submission.
- **GSplat** in the viewport selects native or **Points (debug)** explicitly and exposes culling, bounding boxes, preview budget and point size. These preferences are saved in `.scn.editor`, separate from runtime scene content. Native rendering is the default.
- Bounding-box picking and center-on-selection work for Gaussian nodes. Captures contain the scene's Gaussian stage before editor overlays. Scene thumbnails also supply the Gaussian context. Compiled `.hgs` changes trigger shared-resource reload.
- Selecting AAA displays an unsupported-renderer message for Gaussian scenes. Orthographic native views also explain that the explicit points mode is available.

Gaussian PLY and binary SPLAT default to [RDF conversion at import](SPECS_GAUSSIAN_SPLATTING_HGS2.md#binary-splat-coordinates). For binary SPLAT, Studio exposes **Source axes** and saves `splat-axes` in the default profile. Select **Y up (RUB)** to preserve an already converted capture. The Houseplant fixture uses **Y down (RDF)** with zero pre-rotation and zero node rotation. SPZ keeps its stored axes. Scene JSON stores degrees and the runtime transform API uses radians. Off-center native/point projection alignment is covered by the GPU probe.

## Verification

Executed on macOS ARM64 / Metal:

- Engine, Lua bindings, tests, AssetC and Studio built successfully. Studio was packaged and locally signed with the repository's existing packaging tool.
- Canonical core shaders, including both point shaders, compiled with **0 AssetC failures**; tutorial core mirror check passed.
- Scene tests passed: shared components/resources, JSON and v12 round trips, independent v10/v11 fixtures, duplication, garbage collection, missing/queued assets, bounds, failed-reload retention, malformed Gaussian data and culling/depth conventions.
- The GPU scene probe passed global multi-instance sorting, culling on/off pixel equivalence, inherited translation, opacity/enabled behavior, invalid scale, splat/view budgets, explicit orthographic preview, off-center native/mesh projection alignment, and opaque mesh depth in both modes. PNG captures are emitted by the probe.
- Packaged Studio smoke checks exercised project import/compilation, native and points scenes with two visible Houseplant instances plus one distant instance, viewport captures and clean shutdown. The points-mode smoke also exercised repeated picking, rectangle selection and window resizing. The fixture generator lives in `harfang3d-studio/studio/tests/make_gaussian_fixture.py`.

The full existing engine suite is **not green** on this host: 51 of 56 test groups passed. Failures occurred in `foundation.math`, `foundation.vec3`, `foundation.mat3` (floating-point equality), `engine.assets` (relative temporary archive paths), and `engine.audio` (SIGSEGV). These areas were not changed. The targeted scene suite and GPU probes pass independently. D3D11 and hardware without compute support have not been execution-qualified for this integration.

Example GPU check, from the engine repository after compiling the canonical core assets:

```sh
python3 harfang/tests/run_gaussian_scene_probe.py \
  --gsplatc ../build/lua-cmake/tools/gsplatc/gsplatc \
  --lua ../build/lua-cmake/extern/lua/lua \
  --module ../build/lua-cmake/languages/hg_lua \
  --assets /path/to/compiled/assets --output /path/to/probe-output
```

The native pass retains its center-depth approximation. Arbitrary interleaving with transparent meshes, Gaussian shadow participation, AAA buffers and temporal integration remain separate work.
