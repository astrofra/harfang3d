# Gaussian splatting in HARFANG Studio and the scene graph

Date: 2026-12-07. Status: historical feasibility study and implementation proposal. The classic-forward baseline is now implemented on `gsplat-editor`; see [implementation, usage and validation](GSPLAT_EDITOR_IMPLEMENTATION.md), including the explicitly documented differences from this proposal.

Baseline source inspected for the study: HARFANG3D `d6098884ad4cdae7b07e5c93d8f25960b43ac6d4` and HARFANG Studio `230ba182ae43a92179f8d5452793264df79433c0`. Studio links below assume the current sibling checkout, `harfang3d-studio`. Existing unrelated working-tree changes were left untouched.

This study extends the [forward-pipeline feasibility study](SPECS_GAUSSIAN_SPLATTING_FORWARD_PIPELINE_FEASIBILITY.md) to cover a native node component, multiple Gaussian assets, Studio authoring, persistence and an explicitly requested point-cloud preview. Classic forward is the delivery target. AAA integration is deferred.

## 1. Recommendation

**Proceed with a native `GaussianSplat` scene component and a dedicated Gaussian stage in classic forward. Reuse the existing C++ Gaussian renderer.** The required rendering change is principally pass orchestration, not a rewrite of the forward material shaders.

The intended sequence is:

```mermaid
flowchart LR
    A[Opaque meshes: color and depth] --> B[Gaussian compute: project, global sort, gather]
    B --> C[Gaussian draw: blend into the same target]
    C --> D[Transparent meshes]
    D --> E[Studio overlays]
```

Collect all eligible Gaussian nodes for a camera into **one native submission**, with one world matrix and a unique instance ID per node. The same source model can be shared by several nodes; different models can participate in the same sort. Do not render each node as an independently sorted transparent cloud when clouds may overlap.

Include **CPU frustum culling per Gaussian node** in the first delivery. Test a transformed asset bounding box with a conservative footprint margin before adding the instance to the common submission. This is automatic visibility rejection, separate from the explicitly selected point-preview mode.

Provide a separate **Points (debug)** viewport mode using static colored billboard geometry. It must remain off by default and activate only through an explicit Studio action. It is useful for placement, diagnosis, orthographic editing and hardware without the native compute capabilities. It must not silently replace native rendering.

Use meshoptimizer point simplification for this preview after the planned dependency update. Treat its use for reduced native Gaussian assets as an experiment requiring image validation, not as a guaranteed Gaussian LOD solution.

| Requirement | Assessment | Main work |
| --- | --- | --- |
| Move and rotate a cloud with its node | Already supported by the native instance API | Scene collection and Studio component |
| Scale through the node | Positive uniform world scale supported | UI constraints and inherited-transform validation |
| Combine multiple Gaussian assets | Already supported in one native submission | Gather nodes, assign IDs, enforce the aggregate budget |
| Reject whole clouds outside the camera view | Feasible using existing box/frustum utilities | Conservative Gaussian footprint handling and per-view instance filtering |
| Blend with opaque 3D geometry | Supported using the existing depth test, with center-depth approximation | Shared framebuffer and explicit pass placement |
| Arbitrary interleaving with transparent meshes | Not solved by the proposed stage | Separate transparency research |
| Save, duplicate, undo and reload the component | Feasible, currently absent | Engine serialization, resource management and Studio |
| Static point/quad preview without compute | Feasible, currently absent | Offline preview generation and a small graphics shader |
| Full AAA participation | Outside this delivery | Separate color, depth, attribute and temporal contracts |

## 2. What is already implemented

The current checkout is the authority for implementation claims. Older reports supply historical execution evidence, not proof that the proposed component already works.

| Source | Observed behavior | Consequence |
| --- | --- | --- |
| [`gaussian_splat.h`](../harfang/engine/gaussian_splat.h) | `GaussianSplatInstance` contains model, world matrix, ID and opacity. `SubmitGaussianSplats` accepts a vector of instances, camera, rectangle, renderer, retained render data, settings and target. | The requested runtime abstraction already has a suitable C++ foundation. |
| [`gaussian_splat.cpp`](../harfang/engine/gaussian_splat.cpp), `SubmitGaussianSplats` | Validates all instances, orders descriptors by unique ID, projects instances into shared storage and sorts their splats globally. | Multiple nodes must feed a common list, not independent per-node draws. |
| Same source, submission scheduling | A nonempty compact submission reserves two views: compute and sequential graphics. Unchanged validated inputs reuse the compute result. | Multiple instances do not require two views each. Keep render data alive between frames. |
| Same source and [`compute.cpp`](../harfang/engine/compute.cpp) | No target clear; premultiplied blending; optional `LESS` depth test; no depth writes in the normal Gaussian draw. | Existing opaque depth can be reused directly. |
| [`project.sc`](../core-package/core/gaussian_splatting/project.sc), [`splat_vs.sc`](../core-package/core/gaussian_splatting/splat_vs.sc), [`splat_fs.sc`](../core-package/core/gaussian_splatting/splat_fs.sc) | Compute projects covariance and evaluates SH color; graphics draws Gaussian footprints at center depth. | The native renderer is already more than a colored-point renderer. |
| [`scene_forward_pipeline.cpp`](../harfang/engine/scene_forward_pipeline.cpp), basic rendering path | Classic forward submits an opaque view followed by a transparent view. | There is a concrete insertion point between them. |
| [`scene.h`](../harfang/engine/scene.h), [`node.h`](../harfang/engine/node.h) | Fixed component slots and generational component pools; no Gaussian slot. | A real component requires engine changes beyond a Studio plugin. |
| [`scene_load_json.cpp`](../harfang/engine/scene_load_json.cpp), [`scene_load_binary.cpp`](../harfang/engine/scene_load_binary.cpp) | Components have explicit tables and node references. Current binary writer is version 11; loader accepts 10 and 11. | Add format-aware persistence and retain both legacy readers. |
| [`assetc.cpp`](../tools/assetc/assetc.cpp), [`gsplatc`](../tools/gsplatc/main.cpp) | Opted-in `.ply`, `.splat` and `.spz` inputs compile to `.hgs` through existing metadata profiles. | Reuse the import toolchain; do not decode source formats every frame. |
| [`gaussian_splat_data.h`](../harfang/engine/gaussian_splat_data.h) | HGS2 has CPU-only read functions and canonical position, scale, rotation, opacity and SH data. | Preview generation can avoid GPU readback and native compute allocation. |
| [Studio scene document](../../harfang3d-studio/studio/core_plugins/scene_document.cpp) | Has Add Component UI, binary snapshots, JSON saves, forward/AAA selection and a shared color/depth viewport target. | Extend the existing editor workflow rather than adding a second viewer. |

The [Metal qualification report](GSPLAT_MACOS_OPTIMIZED_VALIDATION.md) records native composition, sorting, cache and tutorial checks. The [earlier forward study](SPECS_GAUSSIAN_SPLATTING_FORWARD_PIPELINE_FEASIBILITY.md) records a D3D11 opaque-mesh/Gaussian pixel probe. Neither qualifies a Studio component or the actual new scene-forward insertion.

This investigation is a source audit. No new GPU benchmark or end-to-end Studio prototype was executed for it.

## 3. Scene component and ownership

### Component data

Add `NCI_GaussianSplat` after the existing component slots, preserving their numeric values. Follow the established `Scene`, `Node`, component-pool and `ComponentRef` conventions.

The minimum component contains:

- A typed Gaussian model resource reference, serialized as a logical compiled asset name such as `captures/room.hgs`.
- An opacity multiplier in `[0, 1]`, default `1`.
- An enabled flag if independent visibility from other components on the same node is needed; node enable/disable remains authoritative.

Do not store a second transform in the component. Use the evaluated world matrix of the node's `Transform`, including parenting, animation and scene instancing. Studio should add a missing Transform together with the component in the same undo operation. A runtime component without a valid Transform is skipped with a diagnostic.

Proposed public methods include `Scene::CreateGaussianSplat`, `DestroyGaussianSplat`, `Node::SetGaussianSplat`, `GetGaussianSplat`, `HasGaussianSplat` and `RemoveGaussianSplat`, plus resource/opacity accessors. These names are proposals, not existing APIs. Add bindings through [`bind_harfang.py`](../binding/bind_harfang.py).

Keep the component independent of `Object`. A Gaussian is not an ordinary triangle model/material display list. A node may contain both if deliberately authored; removing either must leave the other intact, and bounds must include both.

### Separate three lifetimes

| Owner | Data | Sharing rule |
| --- | --- | --- |
| Project/application resource cache | Compiled asset identity, load state, model handle, metadata and optional preview buffers | Share immutable models between nodes and documents using the same resource context |
| Node component | Resource reference, opacity and enabled state | Independent authored values; duplicating a node shares the asset |
| Rendering context | Gaussian renderer/programs and retained render data per camera/pass | Share programs; keep independent scratch/cache state for independently scheduled views |

Extend the `PipelineResources` resource-management surface with a typed Gaussian cache and loading queue, or an owned Gaussian substructure behind that surface. This keeps scene loaders, resource lookup and Studio project cleanup coherent. A separate global map owned only by Studio would leave runtime scene loading incomplete.

Resolve the header dependency deliberately: `gaussian_splat.h` includes `compute.h`, which includes `render_pipeline.h`. A direct reverse include would be cyclic. Extract lightweight handle/reference declarations into a dependency-light header, or hide cache storage behind an implementation object. No renderer algorithm rewrite is required.

Copies of `GaussianSplatModel` share storage, and explicit `DestroyGaussianSplatModel` invalidates every alias. The generic [`ResourceCache::Update`](../harfang/engine/resource_cache.h) invokes its destruction callback before replacing an entry. Therefore, do not blindly use explicit native destruction as the Gaussian cache replacement callback. Release the cache's ownership and retire old shared storage safely; retained render submissions may still reference it. Prepare a replacement fully, publish it at a safe submission boundary, and keep the last valid model if rebuilding fails.

Add lifecycle handling for clear, orphan collection, duplication, project close, pending loads and renderer shutdown. Studio undo snapshots must store resource names and component values, not GPU buffers or entire point arrays.

### Collection and multiple clouds

After scene world matrices are current, collect enabled, loaded Gaussian components. Respect both ordinary node disabling and disabling through a scene instance. Use a collision-free runtime mapping from scene/node identity to `uint32_t` IDs; do not use component IDs when one component can be shared by several nodes, or assume bare node indices are unique across merged scenes.

Keep instance identities stable while nodes live. Reject invalid components before assembling the valid submission, with a diagnostic tied to the offending node. The native API rejects the whole list for an invalid transform/model or duplicate ID, so one bad editor node must not make all other clouds disappear without explanation. Expose/reuse native validation rather than maintaining a divergent copy of its numeric rules.

Submit all interacting clouds together. Two instances of a model share source GPU buffers, but each contributes its full splat count to projection, sorting and scratch capacity. The current native budget counts submitted splats before per-splat GPU visibility rejection.

Perform the node-level visibility test before constructing that final list and checking its aggregate budget. Only retained instances count against the submission limit; partially visible clouds still contribute their full loaded count. Keep stable IDs when nodes leave and re-enter the view. Bounds and visibility are per instance/per camera, while local asset bounds are shared.

## 4. Transform and camera contract

| Operation | Current native support | Initial Studio behavior |
| --- | --- | --- |
| Translation and rotation | Yes | Normal node tools |
| Positive uniform world scale | Yes | Uniform scale control for Gaussian content |
| Nonuniform scale, shear or reflection | Rejected by validation | Explain the unsupported world transform; keep the authored transform intact |
| Parenting and animation | Through the supplied world matrix | Supported when the evaluated world transform remains valid |
| Perspective, including supported off-axis projection | Yes | Native rendering |
| Orthographic camera | Rejected | Explicit status and user-selectable Points (debug) mode |
| Scaled/nonrigid view matrix | Rejected | Validate the actual camera view matrix |

Validate the **world** matrix, not only local TRS. A parent can introduce nonuniform scale or shear even when the child has unit local scale. Group manipulations in global space can also violate the native contract. Do not silently clamp an existing hierarchy or switch it to the preview representation.

The projection shader already transforms covariance factors through the instance linear matrix. For a future affine extension, the geometric rule is `mu_world = A * mu + t` and `Sigma_world = A * Sigma * transpose(A)`. However, removing the CPU validation alone is insufficient: current SH evaluation assumes a normalized instance rotation. Define how directions map into the capture frame under stretching/reflection and test shading, near-plane behavior and degeneracies.

Native orthographic support is a separate, plausible enhancement: implement the appropriate projection Jacobian and view-direction treatment for SH, then qualify clipping and depth. Its value for Studio is high, but it is not already provided by the API.

Keep asset normalization consistent across native and preview representations. For scene assembly, preserve source units/origin by default; the current import API defaults to `normalize = false`, although tutorial metadata may opt in. Any import-axis or normalization transform must affect both representations identically.

## 5. Forward integration and composition

### The additional stage

Insert a typed Gaussian submission request between the existing classic opaque and transparent blocks in `SubmitSceneToForwardPipeline`. Reuse the existing renderer's compute chain and graphics program. No new PBR material feature or shader permutation is needed for the native Gaussian color pass.

The stage receives the exact mesh `ViewState`, framebuffer and viewport rectangle. It preserves color and depth and uses `depth_test = true`. In compact mode it uses one compute view followed by one sequential draw view. Empty collections consume no Gaussian views. Compute caching can eliminate dispatches on static inputs, but the graphics pass must redraw against the current mesh color/depth every frame.

Reserve IDs through the shared `view_id` allocator. Do not hard-code views or reuse `SFPP_Transparent` for the Gaussian draw: mesh draw-call sorting and native per-splat sorting are different operations. Retain the native sequential graphics order. BGFX orders work through view/sort keys rather than C++ call order alone; see its [ordering documentation](https://bkaradzic.github.io/bgfx/internals.html) and the checkout's [`bgfx_p.h`](../extern/bgfx/bgfx/src/bgfx_p.h).

Keep one internal implementation of classic submission, with an optional Gaussian request. Expose a result-bearing overload/helper accepting a persistent Gaussian rendering context, and route the corresponding high-level scene submission through it. Studio uses that route automatically after initialization; application code opts into the context once and does not manually visit every node each frame. Preserve existing function signatures and scene-only behavior. Legacy calls used on a scene containing Gaussian components must report that Gaussian rendering is not configured rather than silently pretending to provide the full scene.

`SceneForwardPipelineRenderData` is currently created on the stack by the high-level helper and by Studio each frame. It can carry collected descriptors, but should not become the sole owner of persistent Gaussian scratch storage. Keep that in the explicit context, keyed by stable camera/pass identity, and release unused view caches.

Return the native submit result and collection diagnostics. Preflight validation failures leave `next_view` unchanged, but a dispatch failure after partial submission can advance it. Respect the returned allocator state; do not rewind and reuse views already submitted. Continue rendering ordinary scene content and editor overlays with an explicit error status. No extra `Frame`, CPU/GPU readback or hidden flush belongs in this stage.

### What shared depth does and does not solve

Opaque meshes write color and depth first. A Gaussian fragment behind opaque depth fails the test; a nearer Gaussian contributes premultiplied color over the mesh. This provides a useful mixed scene without copying or merging two independently rendered Z-buffers.

All pixels in a native splat footprint use its projected **center depth**. This is an approximation near large splats and intersecting surfaces. The Gaussian pass does not create an opaque surface or write normal mesh depth. Later depth-based effects and picking cannot infer Gaussian surfaces from the unchanged mesh Z-buffer.

The recommended initial ordering places transparent meshes after Gaussian color. This is a declared composition policy, not general transparency correctness: a glass surface geometrically behind a Gaussian may still blend over it because the Gaussian did not write depth. Appending Gaussians after all meshes merely reverses this problem. Sorting whole nodes by their origins cannot resolve interpenetrating clouds or mesh/cloud intersections.

For the first delivery, qualify opaque and alpha-tested meshes with native Gaussians, and document the transparent-mesh limitation. Treat joint transparency, order-independent approximations and representative Gaussian depth as separately scoped options.

### Existing API proof path

The following uses existing APIs and illustrates the minimum opaque-scene composition, before the proposed between-pass hook exists. Assume models, renderer, render data, node transforms and camera are valid and initialized outside the frame loop:

```cpp
std::vector<hg::GaussianSplatInstance> instances;
instances.push_back(hg::MakeGaussianSplatInstance(
    room_model, room_node.GetTransform().GetWorld(), 1, 1.f));
instances.push_back(hg::MakeGaussianSplatInstance(
    plant_model, plant_node.GetTransform().GetWorld(), 2, 1.f));

hg::SceneForwardPipelinePassViewId mesh_views;
hg::SubmitSceneToPipeline(next_view, scene, rect, view_state,
    pipeline, resources, mesh_views, target);

hg::GaussianSplatRenderSettings settings;
settings.depth_test = true;
const auto result = hg::SubmitGaussianSplats(next_view, rect, view_state,
    instances, renderer, persistent_render_data, settings, target);
// Surface result.ok/message; this example appends after mesh transparents too.
```

This is a proof path, not the final Studio integration. In the delivered component route, scene collection constructs the instances and forward submission places the call between mesh passes.

## 6. Persistence, assets and compatibility

Implement the component in both JSON and binary scene serialization. JSON currently uses component tables plus positional node component indices; old files have no Gaussian slot. Read that absence safely and retain existing component numbers. New files should declare the new capability/schema where practical. Older Studio versions may otherwise ignore and then discard unknown JSON data when saving; do not claim backward editing compatibility.

Bump binary scene format from 11 to the next available version, with explicit version-gated tables and node fields. Keep readers for **both 10 and 11**; simply changing `GetSceneBinaryFormatVersion()` would make the current loader reject version 11. Coordinate this change with other pending scene-format work, including the Object shadow policy proposed in the [meshoptimizer study](SPECS_MESHOPTIMIZER_UPGRADE.md), rather than independently assigning conflicting version numbers.

Cover full scenes, selected-node binary streams, scene instances, duplication and snapshots. [`DuplicateNodes`](../harfang/engine/scene.cpp) uses binary serialization, while Studio uses it for undo and clipboard operations. A JSON-only implementation would appear to save correctly but lose the component during editing.

Resource handling must support synchronous/queued loads, file/assets providers, missing resources and `LSSF_DoNotLoadResources`. Keep asset names even when GPU loading is disabled so offline scene cooking and inspection remain lossless. Review the existing load-option bit masks before adding queue flags; do not allocate a new flag by assuming all current values are independent bits.

Use the existing source-to-runtime path:

```text
source .ply/.splat/.spz + .meta
    -> assetc / gsplatc
    -> compiled .hgs
    -> shared runtime model resource
    -> GaussianSplat component instances
```

Not every PLY or SPZ revision is supported: the current importer accepts its documented binary Gaussian PLY layout, headerless 32-byte SPLAT layout and gzip SPZ versions 2/3. Reuse its validation and actionable errors. Studio should expose the existing Gaussian metadata fields and resolve source names to compiled `.hgs` outputs. Preserve collision checks when several source formats would produce the same output name.

Keep native shader compilation in `assetc` and package the canonical `core/gaussian_splatting` outputs for the actual backend. Backend-specific shaders and common HGS assets have different cache identities. A source folder containing `.sc` files is not a complete runtime package.

## 7. Studio workflow

### Authoring and display

Add **Add Component > Gaussian Splat** and a corresponding Add Node/resource-browser action. Use existing snapshot transactions, read-only scene-instance restrictions and multi-selection conventions.

The inspector should expose the asset, opacity and visibility, with read-only loaded/source counts, SH degree, load/error status and transform compatibility. Put render-quality controls such as maximum SH degree and pixel-radius cap at viewport/context level initially: they are global to a native submission today. Per-node SH settings would require extending projection parameters; separate submissions would undermine global ordering.

Add a viewport menu with **Native** as the default and **Points (debug)** as an explicit override. Store preview preferences in Studio document/user settings, not as the scene's runtime appearance. Do not switch to Points automatically while dragging, when compute is unsupported or when entering an orthographic view. Show why Native is unavailable and leave the explicit mode choice to the user. Source data and node transforms remain identical in both modes.

Integrate Gaussian rendering before Studio's screenshot capture and overlays. `DrawAdditionalContent` runs after normal scene submission and `UpdateScreenshot`, so using only that plugin hook would place the cloud too late for normal pass ordering and could omit it from screenshots.

The current Studio target is BGRA8 plus D32, requested at 8x MSAA with a write-only depth attachment. Native Gaussian depth testing does not require sampling that attachment. Qualify this actual target, backend MSAA negotiation and resolve path; prior RGBA8+D24 probe results are not a substitute.

While AAA remains deferred, keep components editable and serializable in AAA documents, show an explicit unsupported-native-rendering status, and let the user select classic forward. Do not silently append native Gaussian color after AAA and label that full support.

### Bounds, selection and navigation

The existing model bounds exposed by `GetGaussianSplatBoundsMin/Max` enclose **centers**, not complete Gaussian footprints. Do not test these bounds against an unmodified mesh frustum: a center outside the image can still produce visible Gaussian pixels. Use the conservative procedure below for rendering.

For framing and selection, compute support-aware local bounds once during import or loading from centers and covariance. For a Gaussian with covariance `Sigma`, the axis extents of its three-standard-deviation ellipsoid are `3 * sqrt(Sigma[j][j])`; union these extents around all centers. This is a geometric support bound, not a proof of containment for the current projected, filtered raster footprints. Update `Node::GetMinMax` and `Scene::GetMinMax`, currently centered on Objects/instances, to include Gaussian content and unions for mixed nodes. Keep center and support bounds distinct; HGS2 validates its existing bounds against center positions, so do not repurpose those fields without a format change.

### First-delivery frustum culling

Reuse [`TestVisibility(const Frustum &, const MinMax &)`](../harfang/foundation/frustum.h), [`Mat4 * MinMax`](../harfang/foundation/minmax.h) and the existing per-view preparation pattern in `PrepareSceneForwardPipelineViewDependentRenderData`. No compute pass, depth readback or new material shader is needed.

The initial algorithm is:

1. Keep the local center AABB with each loaded model. Recompute the world AABB from the node's evaluated world transform when the transform or asset revision changes; include parenting and animation. Transform the complete box, not only its minimum and maximum corners.
2. Derive a conservative culling frustum from the exact camera projection and drawable viewport size, including the footprint margin described below. This culling projection is separate from the unchanged rendering projection.
3. Test each enabled, valid instance's world box. Reject only `V_Outside`; retain both `V_Inside` and `V_Clipped`, including boxes intersecting the camera/near plane. On invalid or uncertain culling data, retain the instance and surface a diagnostic rather than risk a false rejection.
4. Collect retained instances and call `SubmitGaussianSplats` once. If none remain, skip the Gaussian stage entirely. Continue using the same stable IDs and global ordering for retained clouds.

**Conservative initial margin, derived from the current shader:** `project.sc` limits both projected principal standard deviations to `R = settings.max_pixel_radius`. Its quad half-extent on either image axis is at most `3 * sqrt(2) * R` pixels. Expand the viewport by that amount plus a rasterization/numerical guard before testing the center boxes. In projection terms, divide the complete X and Y rows by `1 + 2 * margin / width` and `1 + 2 * margin / height`, respectively; retain the depth mapping and use the exact camera transform. Scaling the complete rows also preserves the intended expansion for off-axis perspective.

This proposal deliberately bounds the full raster quad, including the footprint after the shader's filtering and radius cap, rather than assuming a projected 3D ellipsoid exactly matches it. It allows a first implementation using existing center metadata without changing HGS2. It can be loose when the radius cap is large; profile false positives before pursuing a tighter per-asset covariance-based margin. Tie the formula to the shader recipe and revise it if the footprint/clipping algorithm changes. Qualify frustum depth-plane construction against `homogeneousDepth`: the current generic `MakeFrustum` extracts its near plane with `W + Z`, while a `[0, 1]` clip-depth interval has a different exact near plane.

The Points (debug) mode uses its own maximum marker extent, since its shader does not use the native Gaussian radius cap. A world-size marker needs a transformed support bound; a pixel-size marker can use the corresponding padded-frustum approach. Unknown shader bounds disable rejection for that representation. Bounds visualizations should distinguish center/support boxes and optionally show the expanded culling volume.

Enable this conservative culling by default once qualified, and provide Studio controls to **Show Gaussian bounds** and **Disable Gaussian frustum culling** for comparison. Add candidate/retained/culled node counts and retained splat counts to diagnostics. Culling is transient per-camera state, not a serialized node-disable operation, so culled nodes remain available in the scene tree and can be framed/selected.

This first level saves projection dispatches, global sort/gather work and draw work for rejected instances. It does not unload their source models, immediately shrink retained scratch buffers, or reduce a partially visible cloud's submitted count. A change to the visible instance set invalidates native compute-cache reuse as expected. The existing per-splat GPU rejection still runs inside retained clouds, and currently does not compact their allocated sort range down to only visible splats.

This is **frustum culling**, not rejection of a cloud hidden behind an opaque wall. Keep occlusion queries/HiZ outside the initial scope. If one very large capture is almost always intersecting the frustum, a later partition into bounded chunks or a hierarchy can improve rejection. All surviving chunks must still enter a common Gaussian sort; that extension needs resource ranges/partitions and is distinct from merely adding more independently drawn nodes.

### Selection

Studio's [picking plugin](../../harfang3d-studio/studio/core_plugins/scene_document_picking_plugin.cpp) currently draws ordinary model geometry into a picking target and also draws node-origin handles. A Gaussian node can retain origin/tree selection, but accurate visible-cloud selection does not come for free. Native instance IDs are not currently emitted as a picking image.

For the initial usable editor, add explicit approximate selection using a bounds handle or sparse point proxy, respecting mesh depth where appropriate. Label that approximation and preserve selection cycling for overlapping nodes. An optional later ID pass can implement a defined alpha-threshold or contribution-based selection policy; it needs ID propagation through native gather/draw and cannot be inferred from mesh depth. Selection of individual Gaussians is outside scope.

### Concrete Studio edit surface

| Area | Files |
| --- | --- |
| Component inspector, native viewport integration, snapshots, screenshots | [`scene_document.h/.cpp`](../../harfang3d-studio/studio/core_plugins/scene_document.cpp) |
| Add Node action | [`scene_document_add_node_plugin.cpp`](../../harfang3d-studio/studio/core_plugins/scene_document_add_node_plugin.cpp) |
| Scale constraints and mixed selections | [`scene_document_transform_gizmo_plugin.cpp`](../../harfang3d-studio/studio/core_plugins/scene_document_transform_gizmo_plugin.cpp) |
| Selection/proxy rendering | [`scene_document_picking_plugin.cpp`](../../harfang3d-studio/studio/core_plugins/scene_document_picking_plugin.cpp) |
| Resource types, fields and source/compiled-name mapping | [`register_core_plugins.cpp`](../../harfang3d-studio/studio/core_plugins/register_core_plugins.cpp), [`ui_helpers.cpp`](../../harfang3d-studio/studio/core/ui_helpers.cpp), [`resource_browser.cpp`](../../harfang3d-studio/studio/core/resource_browser.cpp) |
| Hot reload, project teardown, rendering resources | [`project.cpp`](../../harfang3d-studio/studio/core/project.cpp), [`render_objects.cpp`](../../harfang3d-studio/studio/core/render_objects.cpp) |

Hot reload must replace Gaussian resources explicitly; the present generic model-header path is not a Gaussian loader. Keep native/preview revisions synchronized and avoid recompiling or allocating models inside the viewport draw loop.

## 8. Explicit point-cloud debug mode

The suggested compromise is feasible without compute. Build a reusable static mesh from selected Gaussian centers and DC colors, and orient its small quads or triangles toward the camera in a vertex shader. Prefer quads for an evenly shaped point marker; triangles are a possible lower-vertex-count variant.

For each retained point, store the center, color and corner offsets. Transform the center by the node world matrix, then expand the marker in view space using camera axes, or in clip space with the proper clip-W factor for fixed pixel size. Do not rotate the entire cloud toward the camera. The geometry buffers remain static while camera/node uniforms change.

Use a simple unlit graphics program. For the first debug mode, use opaque or hard-cutout point markers with depth testing and writes; this avoids sorting and is clearly a diagnostic representation. Its visibility is the nearest marker's center-depth approximation. Optional alpha blending would require a sorting/composition policy again and is not part of this cheap mode. Preview markers must not cast scene shadows or become implicit collision/occlusion geometry.

Generate the preview from the same decoded/normalized capture as native rendering, using `ReadGaussianSplatData*` or the importer data before GPU upload. The current GPU model keeps GPU buffers, not a public CPU point array; do not depend on reading those buffers back. Release temporary full CPU data after cooking. On hardware lacking compute, the preview path must be loadable without first creating a native Gaussian model.

Prefer an offline generated preview sidecar through `assetc/gsplatc`, with lazy GPU loading on explicit activation. A bounded one-time CPU build can serve an early prototype. Both approaches need deterministic cache identity, an explicit preview point budget and visible progress/errors. The sidecar naming/schema is new work, not an existing metadata option.

Expose point budget and marker size in Studio. Start with a modest measured budget instead of blindly expanding millions of splats into four vertices each. Split large meshes for index limits or use supported 32-bit indices. Instancing is a later memory optimization; ordinary vertex/index buffers give the simplest baseline.

The preview omits anisotropic Gaussian extent, continuous opacity accumulation and view-dependent SH appearance. It is appropriate for editing and diagnosis, and is not a quality-preserving substitute for native rendering.

## 9. meshoptimizer: preview reduction and possible Gaussian LODs

The [meshoptimizer upgrade proposal](SPECS_MESHOPTIMIZER_UPGRADE.md) recommends moving the engine submodule from v0.17 to pinned v1.3, commit `9e1f07b159d3cb777f1c67ed31fc11fd117986f4`. That upgrade is proposed, not applied in this checkout.

The current [v0.17 header](../extern/meshoptimizer/src/meshoptimizer.h) already declares experimental position-only `meshopt_simplifyPoints`. The pinned v1.3 API is stable and additionally accepts optional float RGB colors and a color weight. It returns indices into the original point array; it does not return merged Gaussian parameters or a Gaussian image-error bound. See the [pinned API](https://github.com/zeux/meshoptimizer/blob/9e1f07b159d3cb777f1c67ed31fc11fd117986f4/src/meshoptimizer.h) and [point simplification documentation](https://github.com/zeux/meshoptimizer/blob/9e1f07b159d3cb777f1c67ed31fc11fd117986f4/README.md#point-cloud-simplification).

### Recommended use: simplify points before creating billboards

Run the simplifier on decoded centers and documented DC-derived display colors, then build markers only for selected indices. Do not simplify the triangles of an already expanded billboard mesh: that targets marker geometry rather than representative cloud samples.

Proposed processing:

```text
decoded Gaussian capture
    -> center + DC-color streams
    -> meshopt_simplifyPoints, explicit target count and color weight
    -> selected original indices
    -> compact static preview markers
```

Use the returned count, validate indices and remap all retained preview attributes together. Record the dependency revision, preview recipe, color conversion, point budget and source/import settings in the cache key. Coordinate this with the cache invalidation work already required by the meshoptimizer upgrade. Simplification remains an explicit cooking option; native LOD0 content stays intact.

### Experimental use: reduce actual Gaussian assets

The same selected indices can identify full Gaussian records. Copy position, scale, quaternion, opacity and every retained SH coefficient together, recompute center bounds and serialize a separate HGS2 asset. This can preserve the runtime renderer API because each selected LOD is still a normal Gaussian model.

However, the simplifier sees only position and optional RGB. It does not optimize covariance, opacity or angular appearance. Removing a Gaussian removes its contribution to accumulated coverage; surviving Gaussians do not automatically grow or change opacity to compensate. Sparse foliage, thin surfaces and overlapping translucent layers are likely stress cases. Multiplying opacity or scale by a global reduction ratio is not a reliable general correction.

Consequently, reduced HGS assets are a useful **pruning experiment**, not an established appearance-preserving LOD system. Compare them against the current deterministic index-based import reduction at equal retained counts, across several views, using silhouette/coverage, RGB and transparency checks. Any Gaussian-aware merging or parameter refitting is a further algorithmic project. The original 3DGS work optimizes anisotropic primitives and their rendered appearance; its representation is richer than point locations alone. [Original research](https://repo-sam.inria.fr/fungraph/3d-gaussian-splatting/).

For a first experimental LOD route, use separate compiled HGS variants and a manifest rather than immediately changing HGS2. Runtime selection, memory residency, hysteresis and visual transitions still need implementation. Do not assume point-count targets provide a screen-space Gaussian error metric, or that swapping between independently generated subsets will be temporally smooth.

Spatial point clustering is another possible meshoptimizer building block for offline partitions and later culling/streaming. It does not reduce point count or replace camera-dependent Gaussian depth sorting. The native renderer would need additional range/visibility handling to benefit from such clusters; merely subdividing an asset into independently blended nodes is not sufficient.

## 10. Budgets, performance and portability

The hard native submission limit is currently **2,097,152 splats**, aggregated across all retained instances after CPU node-level culling. `settings.max_splats` is a validation ceiling, not a request to decimate automatically. Two full Saari instances at 1,307,339 splats each exceed it when both remain in the submission, even when they share one source model. Do not work around the ceiling by splitting overlapping clouds into unrelated submissions; that loses their joint transparency ordering.

The [recorded M3 Pro result](GSPLAT_MACOS_OPTIMIZED_VALIDATION.md) accounts for **795,889,936 GPU bytes, about 759 MiB**, for full Saari SH3 plus native scratch. This is historical native-renderer evidence, not a Studio memory measurement. Models expand into float buffers at runtime; compressed HGS file size is not GPU residency. Independent camera caches add scratch, while duplicated instances of the same model can share source storage.

The same report records 27 dispatches for a changing single-instance full-Saari view and zero on static compute-cache hits. The implementation uses one projection dispatch per instance plus shared clear/sort/gather work. Many small nodes therefore add CPU traversal and projection-dispatch overhead even when the aggregate point count is unchanged. Measure both many-node and large-cloud cases.

Recommended initial controls are explicit reduced import variants, bounded preview point counts, per-viewport quality presets and resource/cache diagnostics. Do not drop splats, switch representation or reduce quality silently. Native SH and pixel-radius settings have different effects from reducing retained count; a smaller pixel-radius cap changes appearance and overdraw rather than source/scratch allocation.

Track resident unique models, selected instance counts, retained scratch capacity per view, dispatches, draw calls, submission time and completed GPU-frame timings. Do not sum `gpu_bytes` reports across cameras without deduplicating shared source models. Reclaim inactive viewport caches and display aggregate-budget failures clearly.

Start qualification with Metal and D3D11, which have existing native execution evidence. Verify compute, RGBA32F image-write/vertex-sampling, binding, texture-size and view-budget requirements on the actual device. Other backends remain unqualified for this integration until tested. The point preview has a lower raster-only requirement, but still needs backend shader compilation and graphics validation.

## 11. Alternatives and extensions

| Option | Value | Recommendation |
| --- | --- | --- |
| Studio-only custom draw plugin | Fast opaque-scene experiment | Useful prototype; insufficient for native component persistence and between-pass placement |
| Native component plus dedicated forward stage | Reuses existing rendering, node transforms and shared sorting | Primary route |
| Static point/quad mesh | Simple, no compute, useful in orthographic views | Explicit debug mode with meshoptimizer point reduction |
| CPU depth sorting plus graphics-only Gaussian projection | Could provide a fuller renderer on restricted hardware | Separate performance/portability project; unnecessary for the first native integration |
| Separate Gaussian color target and final overlay | Independent resolution/postprocessing possible | Only for a concrete requirement; opaque depth must gate contributions before flattening, and final overlays do not solve transparency |
| Coarse authored/generated surface proxy | Picking, collision or approximate occlusion | Optional separate asset with explicit purpose; a point cloud is not automatically a valid surface |
| Gaussian-aware LOD, streaming and cluster culling | Large multi-capture scenes | Later work after measurable content/budget needs |
| Joint mesh/Gaussian transparency | Correctness for more complex mixed scenes | Separate renderer research with a specified approximation/error contract |

AAA will require more than adding the same call after its output. Its internal HDR target, jittered projection and color convention must agree with Gaussian projection; depth, normals, velocity, TAA, DoF and screen-space effects need explicit treatment. Preserve an integration boundary now, but do not add AAA to the initial acceptance scope.

## 12. Implementation stages and acceptance

Indicative effort assumes one developer familiar with the engine and Studio, with working Metal/D3D11 test access. These are planning ranges, not measured commitments. The meshoptimizer dependency upgrade is a shared prerequisite for the proposed v1.3 preview reduction, not included as a second independent upgrade here.

| Stage | Deliverable | Indicative effort | Exit condition |
| --- | --- | --- | --- |
| 1 | Actual classic-forward insertion using existing C++ instances | 1–2 days | Opaque depth oracle, multiple overlapping clouds, preserved allocator/target behavior |
| 1b | Conservative per-node AABB frustum culling and diagnostics | 1–2 days | Culling-on/off image equivalence, reduced work for outside clouds, safe edge/near-plane handling |
| 2 | Native component, resource cache, JSON/binary persistence and bindings | 3–5 days | Round-trip, duplication, scene instances, resource sharing and cleanup |
| 3 | Studio component UI, resource workflow, transforms, selection and screenshots | 3–5 days | Author, save, reopen, undo/redo and manipulate a mixed scene |
| 4 | Explicit raster preview with offline point reduction | 2–3 days | Preview works without compute, remains opt-in and aligns with native content |
| 5 | Platform, lifecycle and mixed-scene qualification | 2–4 days | Required matrix below passes with retained evidence |

This suggests roughly **12–21 developer-days** for the scoped first delivery including node-level culling, excluding dependency-upgrade work, native orthographic/affine extensions, accurate Gaussian picking, production Gaussian LODs, arbitrary transparency and AAA. Unexpected binary-format or backend defects may extend it.

Required acceptance checks:

1. **Persistence:** old JSON and binary versions 10/11 remain readable; new full/selected-node streams round-trip; clipboard, duplicate, instance, undo/redo, save/reopen and missing-resource paths preserve values and names. Snapshot size scales with components, not point payloads.
2. **Transforms:** translate/rotate/uniform-scale a cloud, animate and parent it, test reparenting and disabled instance hierarchies. Reject unsupported world transforms without corrupting authored data or hiding unrelated valid clouds.
3. **Multiple clouds:** distinct and shared models, coincident IDs as a negative control, overlapping depths, insertion-order invariance, node deletion/reuse, and explicit aggregate-limit failure. Compare a combined scene with the equivalent direct native submission.
4. **Composition:** run the existing blue opaque mesh / red rear Gaussian / green front Gaussian pixel oracle through the actual scene-forward path. Test depth-disabled negative controls, alpha cutouts, empty scenes, mesh-only changes on compute-cache hits and later opaque draws proving Gaussian depth remained unchanged.
5. **Editor target:** exercise Studio's MSAA/D32 target, screenshots, resize, Retina scale, viewport offsets, camera changes, several documents and camera caches. Test orthographic/native status and explicit preview selection.
6. **Preview:** camera-facing markers, matching origin/scale/color policy, zero compute dispatches, deterministic selected indices, bounded mesh allocation, explicit opt-in persistence, and successful use when native compute initialization is unavailable. Compare several meshoptimizer point budgets, not just output counts.
7. **Resources:** repeated duplicate/delete/undo, hot reload success/failure, in-flight references, project close/open, shader reload and shutdown. Confirm no shared-model invalidation or memory growth across cycles.
8. **Packaging/backends:** compile and package all required shader stages, assert the actual initialized renderer, and exercise a clean project on Metal and D3D11. Record unsupported configurations rather than counting skipped GPU tests as passes.
9. **Optional Gaussian reduction experiment:** preserve every selected record's attributes; compare equal-count reduction methods across foliage, large splats and translucent layers. Measure image quality and memory/time before offering automatic native LOD selection.
10. **Node culling:** compare enabled/disabled captures while moving and rotating the camera and clouds across every frustum plane. Include large anisotropic splats whose centers are outside the viewport but footprints remain visible, radius-cap changes, off-axis projection, near-plane crossings, a camera inside the box, both depth conventions, MSAA/Retina/resize and preview marker sizes. Test all nodes rejected, re-entry with stable IDs, independent cameras, transformed parents and hot-reloaded/quantized assets. Require no lost visible contributions within the rendering test tolerances; demonstrate fewer submitted instances/splats and dispatches for a wholly outside cloud. Confirm source residency and retained scratch are reported honestly, and that a partially visible cloud still counts in full against the aggregate limit.

Extend the existing [native probe](../harfang/tests/gaussian_splat_native_probe.lua), [native test harness](../harfang/tests/test_gaussian_splat_native.py), [scene tests](../harfang/tests/engine/scene.cpp) and [assetc Gaussian tests](../tools/assetc/tests/test_gsplat.py), with Studio smoke coverage for the new workflow. Keep native-renderer evidence distinct from scene integration, editor usability and point-reduction quality evidence.

## 13. Delivery decision

Build the real native path first: a Gaussian component, shared resource ownership, conservative per-node frustum culling, per-camera global collection and a dedicated forward stage. Add the explicitly selected point preview as an editing tool. Use meshoptimizer for its point-selection role, while qualifying native Gaussian reduction separately.

The main engineering work is making this a reliable scene/editor feature: persistence, resource lifetime, world-transform constraints, budgets, picking and predictable composition. Compute shaders are already encapsulated by the existing C++ renderer and are not, by themselves, a reason to postpone the integration or replace it with a permanent point-cloud approximation.
