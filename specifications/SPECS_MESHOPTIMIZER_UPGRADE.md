# meshoptimizer upgrade, shadow geometry and automatic LODs

- Date: 2026-12-07
- Status: investigation and implementation proposal; no engine or dependency upgrade applied
- HARFANG revision inspected: `d6098884ad4cdae7b07e5c93d8f25960b43ac6d4`
- Current dependency: meshoptimizer **v0.17**, `2126e7b71b2402992817ba9d2a527c827476adaa`
- Proposed dependency: meshoptimizer **v1.3**, `9e1f07b159d3cb777f1c67ed31fc11fd117986f4`

## 1. Decisions and conclusions

1. **Upgrade the existing meshoptimizer submodule to the pinned v1.3 release.** A new vendored copy is unnecessary. Keep the upstream CMake target and MIT attribution. The release was published on 2026-09-25 and was the latest published release when checked for this study. [Upstream release](https://github.com/zeux/meshoptimizer/releases/tag/v1.3).
2. **Add meshoptimizer's version to the geometry compilation hash in `assetc`.** Also include a HARFANG geometry-cooking recipe revision, the exact dependency build identity and normalized effective options. A local experiment confirmed that replacing v0.17 with v1.3 currently leaves previously compiled geometry untouched.
3. **Keep automatic LOD generation and shadow-proxy generation disabled by default.** This reflects the final requested policy. Enable them explicitly through the original `name.geo.meta`, within the existing metadata profiles. Missing metadata must retain today's single-level rendering behavior.
4. **HARFANG already renders shadow maps, but does not have dedicated compiled shadow geometry.** Both directional cascades and spot shadows use the ordinary model buffers with a depth shader variant. Add a shadow representation and its runtime selection explicitly; updating meshoptimizer alone cannot enable it.
5. **The agreed shadow mesh merges equivalent vertices without triangle decimation.** Implement it through a dedicated shadow index buffer referencing the existing vertex buffer. Preserve LOD0 triangle count, multiplicity, winding and coverage. Simplified shadow proxies and shadow LOD selection are outside this scope, even when main-view LOD generation is enabled.
6. **Implement conventional discrete LODs before meshlets or continuous clustered LOD.** An initial preset should request three generated levels, at 50%, 25% and 12.5% of the original triangle count: four levels including LOD0. Ratios are targets constrained by error and topology, not promised output sizes.
7. **Update Harfang Studio's geometry metadata inspector as part of feature delivery.** Expose the enable flags, LOD levels and relevant cooking settings through the existing Apply workflow. Both new features remain disabled by default; users must not need to edit JSON manually.
8. **Separate asset generation from object-level usage.** Add a shadow policy to the scene's Object component and its Studio inspector. Initial modes are `Auto` (use a compatible generated shadow mesh if available), `Original` (always use original LOD0 geometry), and `Disabled` (do not render this object into shadow maps). Asset generation remains disabled by default; the object default is `Auto`. A custom shadow mesh is a future extension, not part of the initial implementation.

The dependency-only compatibility experiment passed for **178 source geometries**, including a skinned model, an empty geometry and a synthetic mesh requiring 32-bit indices. This is evidence for the existing cooking path on macOS ARM64, not a complete platform, rendering or new-feature certification.

## 2. Existing implementation

Repository links below identify the implementation inspected at the revision above. The separate bgfx dependency also contains a meshoptimizer v0.17 copy; it is not the engine's meshoptimizer target.

| Area | Evidence | Consequence |
| --- | --- | --- |
| Dependency | [`.gitmodules`](../.gitmodules), `extern/meshoptimizer`; [external CMake](../extern/CMakeLists.txt), lines 477–493 | Already a pinned submodule, built with `add_subdirectory(meshoptimizer EXCLUDE_FROM_ALL)` and installed with the C++ SDK. |
| Engine linkage | [engine CMake](../harfang/engine/CMakeLists.txt), `target_link_libraries(engine ...)` | meshoptimizer is a public engine dependency; procedural models also use it. |
| Existing optimization | [`ModelBuilder::Make`](../harfang/engine/model_builder.cpp), lines 120–205 | `MOL_None`: no reordering. `MOL_Minimal`: vertex-cache optimization. `MOL_Full`: cache, overdraw at threshold 1.05, then vertex-fetch optimization. |
| Geometry cooking | [`assetc::Geometry` / `ProcessGeometry`](../tools/assetc/assetc.cpp), lines 1408–1450 | Always selects `MOL_Full`; there is currently no metadata option for the optimization level, LODs or shadow proxies. |
| Geometry conversion | [`GeometryToModelBuilder`](../harfang/engine/geometry.cpp), lines 556–636 | Triangulates source polygons, reuses complete vertices and separates material and bone-palette display lists. |
| Source versus cooked files | [`SaveGeometry`, `SaveGeometryModelToFile`](../harfang/engine/geometry.cpp), [`LoadModel`](../harfang/engine/render_pipeline.cpp) | Editable geometry and cooked model have distinct binary layouts despite both commonly using `.geo`. Current cooked format is version 2. |
| Runtime representation | [`DisplayList`, `Model`](../harfang/engine/render_pipeline.h), lines 222–226 and 421–426 | Each display list has one index buffer, one vertex buffer and a bone table. There is no LOD collection or shadow-buffer field. |
| Shadow submission | [`GenerateLinearShadowMapForForwardPipeline`, `GenerateSpotShadowMapForForwardPipeline`](../harfang/engine/forward_pipeline.cpp), lines 217–391 | Uses pipeline configuration 9 (`FPS_DepthOnly`) with ordinary display lists. |
| Buffer selection | [`_DrawModelDisplayLists`, `_DrawSkinnedModelDisplayLists`](../harfang/engine/render_pipeline.cpp), lines 2109–2189 | Both submit `mdl.lists[dl.lst_idx]`; there is no alternate shadow geometry lookup. |
| Scene collection | [`Scene::GetModelDisplayLists`](../harfang/engine/scene.cpp), lines 318 onward; [scene forward pipeline](../harfang/engine/scene_forward_pipeline.cpp), lines 543–567 | Collects ordinary opaque/transparent and skinned lists. Shadow passes receive opaque lists, before camera-specific preparation. |
| Metadata | [`meta.cpp`](../harfang/engine/meta.cpp), [`LoadResourceMeta`](../harfang/engine/render_pipeline.cpp) | Sidecar is `name.geo.meta`. Scalar `GetMetaValue` falls back from the requested profile to `default`; `GetMetaTag` does not provide equivalent fallback or nested-object merging. |

No geometric LOD generation or automatic model-LOD selection was found in the inspected engine, bindings and `assetc` paths. Texture mip levels and the HiZ pyramid are unrelated.

### Existing shadow shaders impose real constraints

The built-in [PBR vertex shader](../core-package/core/shader/pbr_vs.sc) skips normal/tangent work for `DEPTH_ONLY`, but still computes skinned positions and forwards UVs when required. The [PBR fragment shader](../core-package/core/shader/pbr_fs.sc) samples base-color opacity and performs alpha cut even in the depth variant. The [default fragment shader](../core-package/core/shader/default_fs.sc) likewise retains opacity-map/alpha-cut processing.

Consequently, a position-only shadow key is valid only when the actual depth program and material do not require additional inputs. It would be incorrect to merge all coincident vertices indiscriminately for foliage, fences, animated meshes or custom vertex deformation.

## 3. Upgrade and dependency management

### Recommended integration

- Change the `extern/meshoptimizer` gitlink to the exact v1.3 commit above. Avoid tracking `master`.
- Preserve the `meshoptimizer` target name and public include propagation. Keep demo and `gltfpack` builds off in HARFANG's normal build.
- Verify static-library/PIC settings, SDK installation/export, header installation and a small external C++ SDK consumer.
- Preserve `LICENSE.md` and update packaged third-party attribution as necessary.
- Audit the Emscripten warning-option workaround against the new upstream CMake. v1.3 has an explicit `MESHOPT_WERROR` option, disabled by default; do not assume removing target-local options affects directory-level options.
- Leave `extern/bgfx/bgfx/3rdparty/meshoptimizer` under bgfx ownership. Its upstream scripts use it for geometry tools/examples. Confirm that no final target links both implementations or accidentally includes the wrong header before enabling additional bgfx tools.

The three functions HARFANG currently calls retain compatible signatures in v1.3. Recompiling the actual `model_builder.cpp` against the new header succeeded in this study. The dependency-only update does not require changing either editable geometry or cooked model format.

If a self-contained source archive is required, vendor the complete pinned upstream source/CMake/license tree **in place of** the existing submodule, with a recorded upstream revision and patch list. Do not introduce a third copy or edit bgfx's private copy to update the engine. A source-distribution requirement, rather than an API requirement, would justify vendoring.

### Build identity and compatibility boundaries

Use the release macro for ordinary invalidation, plus an exact source/patch identity for patched builds: two different revisions can expose the same `MESHOPTIMIZER_VERSION`. The public macro identifies v1.3 as `1030`.

Changing triangle/vertex ordering across library versions is expected. Tests must compare decoded geometry semantics, not demand binary identity with v0.17. Deterministic output from repeated runs of the **same** toolchain/configuration remains a useful requirement. SIMD, compiler and platform differences require their own reproducibility assessment.

## 4. `assetc` changes and regression handling

### Required cache correction

Currently the geometry build context contains:

```text
HARFANG version string
cooked model format version
cook-model
MOL_Full
```

`NeedsCompilation` receives only the `.geo` as its input dependency. The compilation database stores the build SHA, but `LoadCompilationDB` reads and discards it; that field does not enforce geometry invalidation. The daemon maps `.meta` notifications back to the source file, but rescheduling alone is not equivalent to changing the compilation hash.

Extend the context, using stable, explicit serialization:

```text
HARFANG version string
cooked model format version
geometry cooking recipe revision
MESHOPTIMIZER_VERSION
meshoptimizer source commit + local patch identity
selected profile / target cooking configuration
resolved, validated geometry options, including defaults
```

Register `name.geo.meta`, when present, as an input dependency. Include its presence and resolved options in the build decision so removal also restores defaults and recompiles. Hash the entire supported cooking configuration, including ordered LOD levels, shadow input signatures, simplification/error policy and optimization parameters. A change to an unrelated asset must not rebuild every model.

Do not use C++ object bytes, padding, unordered-map iteration or locale-dependent float formatting as the settings serialization. Keep recipe revision and file-format version separate: algorithm/order/default changes need invalidation even if the file layout is unchanged.

**Acceptance:** compile with the old dependency, run the new compiler into the same output directory, observe a rebuild, then run it again and observe zero work. Repeat for metadata edit, addition, deletion and profile change. Missing outputs must still trigger a rebuild.

### Existing issues to separate from upgrade regressions

| Observation | Required treatment |
| --- | --- |
| `cook-model` is read and hashed but never controls `ProcessGeometry`. A local `false` test still emitted a cooked model. | Document this existing ineffective option. Decide its intended semantics separately; do not use it as the LOD/shadow switch or silently change its meaning during the dependency update. |
| `MOL_Full` assumes packed position is float3 at byte zero. | Valid for `GetGeometryVertexDeclaration`; not guaranteed for arbitrary public `ModelBuilder` layouts. Validate the declaration or supply an explicit float-position stream for overdraw. Preserve or diagnose unsupported cases. |
| The return value of `meshopt_optimizeVertexFetch` is ignored. | Harmless for the tested fully referenced geometry path, but use the returned vertex count when compacting new LOD buffers. Never serialize unused tail vertices by accident. |
| Metadata loading tolerates malformed JSON by returning empty data; scalar float helpers reject JSON integers. | Introduce typed geometry-option validation. Distinguish missing optional settings from invalid explicit settings; accept finite numeric values appropriately and reject malformed LOD arrays/ranges. |
| `Validate(geo)` checks several array lengths and indices, but is not a complete hostile/malformed geometry validator. | Add focused checks before new algorithms: finite positions, sufficient skin records, triangle/index validity, valid strides and supported attribute layouts. Include degenerate and non-manifold inputs in the test corpus. |
| Optimization reorders triangles without knowing material usage. | Preserve compatibility defaults for the upgrade. Expose a no-reorder policy for order-dependent content; alpha blending/custom shader behavior cannot be inferred from geometry alone. |

An invalid explicitly requested feature configuration should produce a useful `assetc` error. A supported policy that skips ineligible geometry should emit a structured reason, not pretend that LOD/proxy generation succeeded.

### Cooking sequence

Preserve the current path when new features are disabled. For enabled geometry features:

1. Load and validate editable geometry and resolved metadata.
2. Triangulate with HARFANG's existing winding, material mapping and bone-palette rules.
3. Preserve full-precision positions/attributes for simplification; do not simplify already quantized normal/tangent bytes as if they were floats.
4. Produce LOD0 and requested LOD candidates, retaining seams and material boundaries according to the policy below.
5. Pack attributes and optimize final triangle order per draw range. Apply overdraw only where enabled and appropriate.
6. Finalize vertex remapping. With a shared vertex buffer, remap **all** LOD index buffers consistently. Do not independently run destructive vertex-fetch reordering on each LOD against one shared buffer.
7. Generate and cache-optimize shadow indices against the finalized vertex mapping. If generated earlier, explicitly propagate every later remap to them.
8. Serialize validated counts, bounds, materials, errors and optional representations; publish outputs only after success.

Keep the source `.geo` intact. Compilation must not write reduced geometry back into the editable asset, nor change collision geometry implicitly.

## 5. Shadow geometry proposal

### Three distinct operations

| Representation | Changes triangle count? | Main benefit / cost | Priority |
| --- | --- | --- | --- |
| Dedicated shadow index buffer, shared main vertex buffer | No | Fewer distinct transformed vertices when normal/UV splits are irrelevant; extra indices, little new runtime machinery. Full vertex layout remains allocated. | First implementation |
| Compact shadow vertex and index buffers | No | Removes unused attributes and compacts equivalent vertices; adds buffers, layouts and ownership work. | Possible follow-up, still preserving triangles |
| Simplified shadow proxy | Yes | Can reduce triangle/raster work, but changes silhouettes and shadow coverage. | Excluded from the agreed scope |

`meshopt_generateShadowIndexBuffer` and its multi-stream form already exist in HARFANG's v0.17 dependency. Their usefulness is not new to v1.3: HARFANG has not integrated them. Upstream describes the shared-buffer mechanism in its [shadow-indexing documentation](https://meshoptimizer.org/#shadow-indexing).

### Safe equivalence keys and runtime eligibility

Generate candidates within a material/bone-palette display list, without merging draw calls across material boundaries:

| Depth behavior | Required equality key |
| --- | --- |
| Rigid opaque built-in depth path | Position |
| Skinned opaque path | Position, all joint indices and weights, with the same palette mapping |
| Built-in alpha-tested path | The above plus UV0 and any other inputs controlling alpha coverage |
| Custom displacement, wind, morphing or alpha logic | Explicit shader-declared input contract; otherwise ordinary geometry |

Use exact equality of the final relevant values initially. Do not epsilon-weld positions for a supposedly lossless shadow optimization. Keep skin palettes, culling state and alpha-test behavior unchanged.

The `.geo` does not contain the complete material programs used by every scene instance. Therefore `assetc` cannot universally infer a safe key from geometry alone. For built-in shaders, it can emit position and position+UV0 candidates, including skin data where present. At submission, the object's usage policy first permits or bypasses proxy selection; the actual material/program then selects a compatible candidate or falls back to the original indices. Store the candidate's required input signature with it. Avoid emitting duplicate candidates when they are identical or offer no reuse benefit.

Use the multi-stream API when the key spans non-contiguous fields; do not accidentally treat a byte prefix containing unrelated attributes as the intended key. Re-run cache optimization on the resulting shadow index sequence. A compact representation needs a dedicated compatible vertex declaration and shader validation on each backend.

### No shadow triangle decimation

The agreed `indexed` mode preserves LOD0 triangles. Enabling `shadow-proxy` only merges equivalent vertex references for the depth pass; it does not run simplification, remeshing or triangle filtering. Preserve existing duplicate/degenerate triangle multiplicity as well. Cache optimization may reorder triangles without dropping them or changing their winding.

Build and submit this representation from **LOD0**, including when main-view LODs are enabled. Selecting a decimated main-view LOD must not implicitly reduce shadow triangles. Unsupported depth programs fall back to ordinary LOD0 geometry, with the existing off-camera caster behavior preserved.

A future lossy shadow feature would require a separate decision and light-space quality validation. Do not expose shadow triangle-ratio, simplification-error or shadow-LOD controls in this implementation. Do not reuse the position-only shadow buffer for the AAA attribute prepass, which also writes normals, roughness and motion information.

### Object-level usage policy and scene inspector

Generation belongs to the source geometry's `.meta`; selection belongs to the **Object component instance**. Two different Object components referencing the same `ModelRef` must be able to choose differently without duplicating or mutating the shared model resource. Nodes intentionally sharing the same Object component retain the engine's existing shared-component semantics.

The inspected [`Scene::Object_`](../harfang/engine/scene.h) stores the model reference, materials and bones. Add the policy there, expose it through [`hg::Object`](../harfang/engine/node.h) / [`component.cpp`](../harfang/engine/component.cpp), and bind it in [`bind_harfang.py`](../binding/bind_harfang.py). Suggested API names are `GetShadowGeometryMode` / `SetShadowGeometryMode`, with enum values `SGM_Auto`, `SGM_Original` and `SGM_Disabled`; these are proposed names, not existing methods. Use stable explicit serialized enum values so a future custom-mesh mode can be added without renumbering existing modes.

| Object mode | Compatible generated proxy present? | Submitted shadow geometry |
| --- | --- | --- |
| `Auto` (default) | Yes | Dedicated LOD0 shadow indices |
| `Auto` | No, still loading, or incompatible with the draw's material/program | Original LOD0 indices |
| `Original` | Either | Original LOD0 indices |
| `Disabled` | Either | None: skip all shadow-map submissions for this object |

`Auto` is conditional use, not automatic generation: with default metadata no proxy is generated and ordinary geometry is submitted. An explicit asset-level enable makes the generated representation available to objects in `Auto`. This keeps generation opt-in while allowing exceptions per scene object. Do not add a force mode that bypasses shader eligibility checks.

`Auto` and `Original` choose a representation for an otherwise eligible shadow caster. `Original` still casts shadows. `Disabled` excludes the object from every directional-light cascade and spotlight shadow map, including all its rigid or skinned material lists. It is an object-level casting control, not a global switch for the light's shadow pass. The object remains visible, can receive shadows from other objects, and retains its main-view depth/AAA passes, main-view LODs, picking and collision behavior. Changing the mode at runtime or in Studio does not require recooking the `.geo`; saving a scene may still invoke the ordinary scene compilation workflow.

Carry the component policy through `Scene::GetModelDisplayLists` into both rigid and skinned submission records. The current [`ModelDisplayList` and `SkinnedModelDisplayList`](../harfang/engine/render_pipeline.h) do not carry it. Add a field or an equivalent per-submission mechanism rather than a mutable flag on `Model`. Preserve the value through culling/sorting and apply it in both directional and spot shadow passes. Material-specific fallback may differ among one object's draw lists. Model reload and geometry/material replacement must re-evaluate availability/compatibility while preserving the authored object policy. Direct draw helpers without an Object component retain original-buffer behavior unless a new explicit policy parameter is supplied.

For `Disabled`, reject shadow submissions before choosing/binding buffers or setting up shadow draw transforms. Filter a shadow-specific view of the records or guard the shadow submit path; do not remove the object from shared `all_opaque`/`all_opaque_skinned` lists used by the main renderer. Check both skinned and rigid paths: current skinned shadow submission bypasses the rigid-frustum-culling loop. When the last caster is disabled, preserve the normal shadow-target clear/update behavior so stale shadows do not remain. Do not equate every generic depth pass with a shadow pass.

In Studio, add a **Shadow rendering** selector adjacent to **Geometry** in the Object section of `harfang3d-studio/studio/core_plugins/scene_document.cpp` (currently around lines 1063–1100). Suggested labels are **Auto — use optimized mesh if available**, **Original mesh**, and **Disabled — do not cast shadows**. Show the effective status separately: active, forced original, casting disabled, no generated proxy, loading, incompatible material, or partially active across material slots. Provide a route to the geometry metadata inspector when generation is missing. Keep the policy editable even when a proxy is not currently available, since disabling casting does not depend on generated geometry.

Use the existing `TakeSnapshot` undo/redo workflow, honor read-only/instance editing constraints, handle mixed multi-node selection and mark the scene modified. Apply changes to the selected Object components only. Do not write to the geometry's `.meta` when changing this selector. Preserve the setting through supported duplication/copy-paste, scene save/load and instancing workflows.

Persist the policy in both scene encodings:

- JSON: add an Object field such as `"shadow_geometry": "auto"`, `"original"`, or `"disabled"`; missing fields in existing scenes resolve to `Auto`. Validate explicit values. Relevant code: [`scene_load_json.cpp`](../harfang/engine/scene_load_json.cpp), Object `SaveComponent` / `LoadComponent`.
- Binary: version the Object payload with the scene format. The inspected current scene version is **11** and its reader accepts 10 and 11. Reserve the next scene version (proposed **12**, subject to concurrent changes), pass the version into Object loading and read the new field only for the new version. Explicitly retain support for both 10 and 11; merely changing the existing `version != 10 && version != current` check would drop version 11. See [`scene_load_binary.cpp`](../harfang/engine/scene_load_binary.cpp). This scene-format bump is separate from cooked **model** v3.

Validate objects sharing one compiled model with different modes, runtime toggling, absent/incompatible proxies, mixed material eligibility, skinned objects, main-view LOD switching, undo/redo, copying and old/new JSON/binary scene round-trips. `Auto`/`Original` retain original shadow triangle counts for eligible draws; `Disabled` submits zero shadow draws/triangles for the object in every shadow view. Verify that disabled casters remain visible and receive other objects' shadows, that disabling the last caster removes its previous shadow, and that re-enabling restores casting. Preserve each object's authored policy across resource reloads.

### Future extension: custom shadow mesh

Reserve an extensible enum design for a future `Custom` mode (a fourth selectable mode after the initial three), referencing a separate compiled model on the Object component. Do not expose a nonfunctional Custom entry or write a custom-model field in the initial GUI. This future reference would be independent of the visible model and would not require automatic shadow-proxy generation for that visible geometry.

Before implementing it, define local-space alignment/transforms, custom-model bounds for shadow culling, material/alpha-cut behavior, rigid versus skinned compatibility, resource dependency/loading/lifetime, and missing/incompatible-resource fallback. A reasonable initial future policy is original LOD0 fallback with a visible diagnostic, rather than silently losing shadows; confirm it when implementing the feature. Never reuse the visible model's palette or materials on an unrelated custom model without validation. Persist the reference in scene JSON/binary data, preserve it in copy/instance workflows and provide a geometry picker in Studio. A hand-authored mesh may have a different topology; this future mode does not change the no-decimation contract of the generated shadow mesh in the current scope.

### Observed opportunity, not a GPU benchmark

Across the 175 static tutorial geometries, the current cooked lists contain 79,183 vertices. Counting exact position keys independently within each list gives **42,554** distinct keys; retaining UV0 gives **67,940**. These correspond to potential reductions of **46.3%** and **14.2%** in distinct referenced shadow vertices, respectively.

These are structural estimates from the decoded buffers. They do not measure vertex-shader invocations, GPU time or overall frame rate. Actual material eligibility, cache locality, shadow-pass count and fragment cost determine the benefit. An index-only representation does not remove the main vertex buffer or automatically reduce its stride.

## 6. Automatic LOD proposal

### Initial scope and defaults

LOD generation is **off by default**. When enabled without a custom levels array, request:

| Level | Target triangles relative to LOD0 | Initial maximum relative error |
| --- | --- | --- |
| LOD0 | 100% | Original |
| LOD1 | 50% | 0.005 |
| LOD2 | 25% | 0.01 |
| LOD3 | 12.5% | 0.02 |

These are proposed starting settings, not measured visual-quality guarantees. Tune them on representative assets. Use a minimum-triangle policy (initial proposal: 64 per draw range), omit duplicate/non-beneficial levels, and report requested versus achieved counts. Topology or error constraints may prevent reaching a ratio. Do not force a result with an aggressive simplifier just to meet the requested count.

Begin with static triangle geometry. Prefer `meshopt_simplifyWithAttributes` for textured/shaded meshes, with explicit, documented attribute weights. Keep strict seam behavior initially. The API retains original vertex references; new positions/attributes from `meshopt_simplifyWithUpdate` would require a separate validation path. See the [tagged API](https://github.com/zeux/meshoptimizer/blob/v1.3/src/meshoptimizer.h) and [simplification documentation](https://meshoptimizer.org/#simplification).

### Quality and topology policy

- Simplify independently by material range; lock shared material/chunk boundaries where independent simplification could create cracks. Preserve correspondence of border vertices across lists. Never collapse material IDs as numeric vertex attributes.
- Protect UV discontinuities, hard normals and tangent handedness as required by the shading contract. Attribute weights need asset-scale/UV-density tuning; one arbitrary weight is not a universal fidelity guarantee.
- Build each initial LOD from LOD0 for an error measured against the same source. If chained simplification is later adopted, accumulate/validate its error rather than treating each local step as total error.
- Store achieved error and actual index count per level. Make level-selection error envelopes conservative and monotonic; do not assume independently requested levels automatically have monotonic errors or useful size reductions.
- Keep LOD0 bounds for conservative culling initially. Per-level tight bounds can be stored as diagnostics, but switching must not unexpectedly cull objects. Skinned bounds require animation-aware handling.
- Preserve an explicit LOD0 bypass and fixed-level debug override. Reimporting/recompiling must keep the original model/material reference stable.

### Skinned meshes

Updating meshoptimizer does not make animated simplification automatically safe. The current pipeline partitions geometry into bone-palette lists and uses four joint indices and four packed weights per vertex.

For the first LOD release, use an explicit `skinned: "keep-original"` policy: enabling LODs on a skinned geometry keeps LOD0 and reports the reason. A strict authoring mode may instead reject the request. This restriction does not prevent lossless shadow indexing when the equality key includes all skinning inputs.

Later support must preserve joint identities, palette mapping and normalized influences, protect deformation-sensitive seams, and validate multiple poses/clips. Joint IDs cannot be averaged as ordinary float attributes. Even retaining original skin data at surviving vertices does not guarantee that the changed triangle topology deforms acceptably.

### Runtime selection

Generation alone does not provide LOD rendering. Add selection to scene submission with these contracts:

- Select per instance and per view, not globally in the shared model resource.
- Prefer a projected-error budget to fixed world-space distances. As a starting perspective estimate, `error_px ≈ error_world × viewport_height × abs(projection_y_scale) / (2 × conservative_depth)`. Use the actual projection convention, near-side bounds depth, conservative world-scale amplification and a near-plane fallback. Orthographic views need the corresponding depth-independent estimate.
- A simplifier's reported attribute-aware error is not automatically a strict geometric screen-space bound. Keep the stored metric/units explicit, separate geometric estimates where needed, and validate silhouette/shading quality with a safety margin.
- Add hysteresis (initial proposal: 15%) and keep the same selected geometry across an object's related main-view passes. Use unjittered camera parameters for stable decisions.
- Handle stereo, reflections, secondary cameras and shadow views independently or with an explicitly conservative shared policy.
- Treat topology changes as a temporal-history event in the AAA path; test velocity, TAA and disocclusion behavior. Cross-fading/dithering is a later shader feature, not part of the simplifier.

Initially share the final full vertex buffer across LOD index buffers. This is simpler and reduces triangle processing without duplicating all attributes, but does not reduce resident vertex memory. Compact per-LOD vertex buffers are an alternative to benchmark later. Maintain list/material/palette mappings when a tiny submesh does not produce every requested level.

## 7. Metadata contract

All keys below are **proposed**, not accepted by the current compiler. They extend the existing `profiles` convention, with a geometry-specific schema. The final default policy is:

```json
{
  "profiles": {
    "default": {
      "mesh-optimization": {
        "schema": 1,
        "level": "full",
        "shadow-proxy": { "enabled": false },
        "lod": { "enabled": false }
      }
    }
  }
}
```

After profile inheritance, a missing enable flag resolves to false. An absent sidecar or geometry-options object therefore keeps both features disabled. A profile may inherit an explicit enable flag from `default`, as illustrated below. Do not create sidecars merely to repeat defaults. Preserve existing unrelated metadata keys.

An explicit configuration enabling both features could be:

```json
{
  "profiles": {
    "default": {
      "mesh-optimization": {
        "schema": 1,
        "level": "full",
        "overdraw": { "enabled": true, "threshold": 1.05 },
        "shadow-proxy": {
          "enabled": true,
          "representation": "indexed",
          "attributes": "auto-safe",
          "simplification": "none"
        },
        "lod": {
          "enabled": true,
          "error-space": "relative",
          "min-triangles": 64,
          "preserve-material-boundaries": true,
          "skinned": "keep-original",
          "levels": [
            { "triangle-ratio": 0.5, "max-error": 0.005 },
            { "triangle-ratio": 0.25, "max-error": 0.01 },
            { "triangle-ratio": 0.125, "max-error": 0.02 }
          ]
        }
      }
    },
    "mobile": {
      "mesh-optimization": {
        "overdraw": { "enabled": false },
        "shadow-proxy": { "enabled": false }
      }
    }
  }
}
```

The mobile profile is an example of a deliberate override, not a universal hardware recommendation. Cache/fetch optimizations remain useful candidates; measure whether overdraw reordering is worthwhile on each renderer/GPU.

Implement recursive object inheritance from `default` to the selected profile, with arrays replaced atomically. In this example `mobile` inherits the enabled LOD policy and all three levels, while disabling shadow generation and overdraw. Existing `GetMetaTag` alone cannot implement that merge. Reject invalid types, unsupported schema versions, non-finite/out-of-range errors, ratios outside `(0, 1)`, unordered levels and unsupported feature combinations. Diagnose unknown keys within `mesh-optimization` to catch misspellings.

`auto-safe` means candidate generation plus verified runtime program eligibility, not permission to guess custom shader behavior. `representation: "indexed"` and `simplification: "none"` are the initial implemented values; future values must not be silently accepted by older compilers.

The sidecar stores **settings**, not generated vertex/index data. Store generated representations in the compiled model and optional compiler reports. Scene/view settings should control runtime pixel budgets and debug overrides; a shared source geometry should not hard-code camera distances into its generated data.

### Harfang Studio geometry metadata inspector

Studio revision inspected for this addition: `230ba182ae43a92179f8d5452793264df79433c0`. The sibling repository implements the inspector in `harfang3d-studio/studio/core_plugins/geometry_support.cpp`, function `EditGeometryMeta` (lines 121–185), registered by `studio/core_plugins/register_core_plugins.cpp`. Paths in this subsection are relative to that sibling repository; Studio changes belong there, alongside the HARFANG compiler/runtime work.

The current inspector reads `GetCurrentProfile()`, exposes `cook-model` and `cook-physics`, and saves with an Apply button. It loads the first selected file's metadata into one static object, then writes that object to every selected path. Its local profile-selector code is commented out. Extend this existing inspector rather than introducing a separate geometry-options editor.

| Control | Behavior |
| --- | --- |
| **Generate optimized shadow mesh** | Checkbox, default off. Maps to `shadow-proxy/enabled`. Help text: “Merge equivalent vertices for shadow rendering; preserve all original triangles.” Controls asset generation; usage can be overridden in each Object inspector. No triangle-reduction control. |
| **Generate LODs** | Checkbox, default off. Maps to `lod/enabled`; reveals the level editor when enabled. |
| **LOD levels** | Show LOD0 as the unchanged original and a list of generated levels. Start with three levels at 50%, 25% and 12.5%, with editable target triangle percentages and maximum errors. Clearly state that targets may not be reached. |
| **LOD quality settings** | Expose minimum triangle count and the supported boundary/skinning policy with clear explanations. Unsupported policies must not appear as working choices. |
| **Optimization settings** | Advanced controls for the supported optimization level and overdraw settings. Do not expose dependency versions or hash internals. |
| **Profile / inherited value** | Identify the active project profile, display resolved values and distinguish inherited values from explicit overrides. Provide a reset-to-inherited action for changed fields. |
| **Compilation result** | Show pending/success/failure state, generated LOD counts, achieved triangle counts and relevant skip/fallback reasons. Shadow statistics must distinguish distinct referenced vertices from unchanged triangle count and allocated vertex-buffer size. |

The `representation`, `attributes` and `simplification` fields are implementation contracts for the initial shadow feature, not user-selectable algorithms. The GUI must not present unsafe position-only welding as a general option. Use the existing translation and UI helper conventions for labels/help text.

Required editing behavior:

- Share geometry-option defaults, profile resolution and validation with `assetc` where practical; otherwise enforce the same schema with common fixtures. An untouched inspector must not create metadata or enable either feature.
- Keep the Apply interaction. Edit a draft, validate it, and save only on Apply; show file-specific failures. Write the source `.geo.meta`, then use Studio's existing asset-compiler integration to recompile and reload. Show compilation success only when the compiler has reported it.
- For multi-selection, compute mixed/inherited states per field. Apply only fields explicitly edited by the user to each file's own metadata. Never clone the first file's whole sidecar over the others. Preserve unrelated keys and profiles, including the existing cooking options.
- An explicit false override must remain distinct from deleting an override: a profile may inherit true from `default`. Reset-to-inherited removes only the relevant override and recomputes the display.
- Refresh appropriately on selection/project/profile changes and external metadata edits. Do not overwrite external changes from a stale draft without detecting the conflict. Disabling LOD generation should preserve authored levels for later reuse while causing the compiler to omit generated LODs.
- Retain the existing `cook-model` control only with an accurate contract: its currently ineffective compiler behavior is documented in section 4 and must not become a hidden prerequisite for the new controls. Do not redefine either existing cooking flag as part of this UI addition.
- Keep geometry thumbnails based on LOD0. Update `MakeGeometryThumbnail`/model information and inspector statistics to understand optional representations without counting all LODs/shadow buffers as one inflated triangle total. A preview should allow inspecting generated main-view LODs and returning to LOD0.

Acceptance includes absent-sidecar defaults, independent enable/disable of the two features, save/reopen, validation errors, inherited overrides, mixed multi-selection without unrelated data loss, external edits, and Apply → `assetc` rebuild → refreshed results. Test with both features enabled that selecting a reduced main-view LOD still uses the original triangle count in shadows.

## 8. Cooked format and engine changes

### Dependency-only update

Keep cooked model format v2 and the existing runtime APIs. Recompile geometry through the corrected cache key. This isolates dependency compatibility from new model layout and rendering behavior.

### Optional representations

Introduce a versioned cooked format, proposed **v3**, only when LOD/shadow support is implemented end to end. Preserve the editable `.geo` format. A v3 model should describe:

- Base vertex buffers/layouts, source LOD0 ranges, materials, bind poses and bone palettes.
- Per-LOD index ranges/buffers, optional vertex-buffer references, bounds and error metric/units.
- LOD0 shadow candidates with their input signatures and explicit buffer ownership, selected independently of main-view LODs.
- Counts, byte sizes and feature flags sufficient for bounds-checked loading and deterministic cleanup.

This is a logical schema, not a final byte-level format. Define and test the actual layout before implementation. Do not serialize optional payloads after a v2 model and rely on old readers to infer them.

New readers must accept v0–v2 as one level with no shadow candidates. Emit v2 when neither feature produces optional data, and v3 when needed. Existing readers reject versions above 2; deployment must pair v3 assets with a supporting runtime. A legacy-target compile should fail with a clear message if incompatible features were explicitly requested, rather than silently dropping them.

Keep existing ordinary `Model::lists` behavior accessible for procedural models and public draw APIs, with optional representation data layered alongside it. Audit loading, `Destroy(Model&)`, resource reload/replacement, bounds queries, model information, scene submission, debug drawing and language bindings. Shared buffers need explicit ownership to avoid double destruction.

A sidecar runtime model bundle is an alternative, but requires additional dependency tracking, packaging, loading and lifetime management. Prefer a single cooked model for the first integrated implementation. Generated files must stay in the compiled namespace, not beside editable source geometry.

## 9. Other useful features and priority

The following priorities are HARFANG-specific recommendations. They do not imply that these facilities are already integrated or that all were introduced in v1.3.

| Feature | Use in HARFANG | Priority / qualification |
| --- | --- | --- |
| Cache/fetch/overdraw analysis | Add cooking diagnostics and identify assets that regress after algorithm changes. | High; compare metrics and GPU timings, not file size alone. |
| Attribute-aware simplification | Conventional static LOD generation with explicit quality budgets. | High, after the dependency/cache update. |
| Shadow indexing | Dedicated depth representations with preserved coverage. | High; requires storage and draw-path changes. |
| Permissive simplification | Help highly split meshes that resist strict simplification. | Later explicit quality mode; keep protected seams and inspect output. It became stable in v1.3. |
| Tangent generation | Potential replacement for the existing MikkTSpace cooking/import calculation. | Separate benchmark and visual comparison. v1.3 exposes a stable API; its default weighting differs, and baked normal maps may need `meshopt_TangentCompatible`. Handle per-corner splits and HARFANG's explicit bitangent representation. |
| Index filtering | Detect/remove redundant or degenerate triangles after packing. | Optional cleanup; duplicate surfaces may have intentional material, blending or custom-shader effects. |
| Vertex/index compression | Reduce cooked disk/download payload. | Separate format/decoder and loading-time project; not automatically a reduction in expanded GPU memory. |
| Quantization | Reduce vertex bandwidth/storage. | Separate shader/layout and quality work. Existing cooking already packs normals, tangents and weights; position/UV compression would change further assumptions. |
| Meshlets and cluster partitioning | Potential finer culling or a future GPU-driven renderer. | Research track. Requires submission/culling architecture; a library upgrade does not create mesh-shader support in HARFANG/bgfx. |
| Continuous clustered LOD (`clusterlod.h`) | Possible large-scene streaming/virtual geometry system. | Separate renderer/storage project, not the initial discrete LOD feature. |
| Voxel remeshing and normal generation | Offline distant proxies or asset repair experiments. | Research only initially. Both APIs remain experimental in v1.3; remeshing requires rebuilding appearance data and may change topology/coverage. |
| Opacity maps / specialized ray-tracing helpers | Potential future specialized renderer integration. | Low for the present shadow-map pipeline; not a replacement for its alpha-tested raster shaders. |

For release status and new functionality, see the [v1.3 notes](https://github.com/zeux/meshoptimizer/releases/tag/v1.3), the [tagged tangent API](https://github.com/zeux/meshoptimizer/blob/v1.3/src/meshoptimizer.h), and [upstream CMake](https://github.com/zeux/meshoptimizer/blob/v1.3/CMakeLists.txt). Avoid adopting the experimental error-clamping or fold-preservation flags as an undocumented dependency of the first stable LOD path.

## 10. Experiments performed

### Method

The repository and submodule remained unchanged. A v1.3 clone and a Release build were created outside the checkout. The upstream demo/test executable completed successfully; its test file explicitly re-enables assertions.

Two isolated `assetc` executables were linked using the existing `build/lua-cmake` dependency artifacts. Current `assetc.cpp` and `geometry.cpp` were recompiled for both; current `model_builder.cpp` was compiled separately against the v0.17 and v1.3 headers. Only the selected meshoptimizer implementation differed between the two cooking paths. Other engine/platform dependencies were reused, so this was **not a complete clean HARFANG build**.

Input corpus:

- All 175 `.geo` files under `tutorials/resources` at the audited revision, copied without metadata to exercise default cooking.
- The recovered source Colossus geometry from `build/gltf-colossus-audit/source/colossus/colossus_idle/Layer.geo`, exercising skin data and palette partitioning.
- A generated 257×257 planar grid: 66,049 vertices, 131,072 triangles, one material, forcing 32-bit indices.
- A valid generated empty source geometry.

Each compiler ran into a fresh output directory with `-job 1`. A decoder compared meaningful vertex-layout fields and, for each display list, the exact multiset of **ordered triangle tuples of complete packed vertex records**. This tolerates triangle-list and vertex-buffer reordering while preserving winding, corner order, all packed attributes and triangle multiplicity. It also checked counts, index ranges/widths, material IDs, bounds, bone palettes and bind-pose bytes.

### Results

| Check | Result |
| --- | --- |
| Upstream v1.3 Release build and demo/tests | Passed, AppleClang 15 / macOS ARM64 |
| Actual HARFANG cooking translation units against v1.3 | Compiled and linked |
| `assetc` compilation | 178/178 inputs succeeded with each library |
| Decoded geometry equivalence | Passed for all 178 inputs |
| Byte-identical outputs | 117/178; the other 61 passed semantic comparison |
| Total cooked bytes | 5,571,352 for each version |
| Total triangles / vertices | 216,713 / 149,309 for each version |
| Total display lists | 182, including 4 skinned lists and 1 list with 32-bit indices |
| Existing cache populated by v0.17, then v1.3 compiler run into the same output | **0 processed: confirms missing dependency invalidation** |
| `cook-model: false` smoke case | Still wrote cooked v2; confirms existing ineffective switch |

Per-input counts and source hashes are retained in [MESHOPTIMIZER_UPGRADE_MEASUREMENTS.json](MESHOPTIMIZER_UPGRADE_MEASUREMENTS.json). The measured one-shot cooking durations are too short and uncontrolled to establish a performance improvement; they are retained only as observations.

No screenshot comparison, GPU benchmark, LOD generation, shadow-proxy rendering, full SDK installation or Windows/Linux/Emscripten build was performed. Skin-buffer equality does not substitute for animated visual testing. The Colossus case has four palette lists and 4,077 cooked vertices; this differs from its editable vertex count because cooking can duplicate vertices across palettes.

### Required implementation validation

| Area | Acceptance criteria |
| --- | --- |
| Dependency-only correctness | Existing default output remains semantically equivalent on representative static/skinned/material/UV cases. Repeat compilation is deterministic within a fixed toolchain. |
| Platforms | Native macOS ARM64, Linux, Windows and supported Emscripten builds; SDK consumer and packaged `assetc` smoke test. Render on Metal and representative GL/D3D/WebGL targets as applicable. |
| Cache | Version/recipe/settings/profile changes rebuild; unchanged rerun does not; metadata deletion and missing output are handled. |
| Geometry edges | Empty, tiny, degenerate, non-manifold, thin, high-UV-seam, mirrored-tangent, multi-material and non-finite cases; both sides of the 16/32-bit index boundary. |
| Shadow indexing | Preserve LOD0 triangle count/multiplicity/winding, including when a reduced main-view LOD is selected. Compare light-space depth/coverage for rigid, alpha-cut and skinned assets; test custom-program fallback and multiple scene materials on the same model. |
| Object shadow policy | Object components sharing a model select independently. `Original` still casts; `Disabled` submits no shadow draws but remains visible and receives shadows. Verify rigid/skinned records, every shadow pass, last-caster clearing, runtime toggles, unavailable/incompatible proxies, reload, bindings and scene-format compatibility. |
| LOD quality | Actual counts, monotonic usable levels/errors, no material-boundary cracks, preserved UV/normal-map appearance, stable transitions and off-camera shadows. |
| Studio inspectors | Disabled generation defaults, independent toggles, level editing, profile inheritance/reset, mixed multi-selection, lossless metadata round-trip, validation/errors and Apply/recompile/reload feedback. Object usage selector has mixed-state editing, effective-status feedback, undo/redo and scene persistence without geometry recompilation. |
| Animation/AAA | Several poses/clips, palette boundaries, motion vectors, temporal history and multi-view decisions. |
| Binary/lifetime | Old model loading, v3 counts/offset validation, unsupported-version diagnostics, reload and repeated destruction without leaks/double frees. |
| Performance | Cooking time/peak memory, cooked bytes, GPU memory, per-pass GPU time and draw/triangle/vertex metrics on a representative corpus. No universal speedup threshold before establishing baselines. |

## 11. Implementation sequence

1. **Dependency and cache:** pin v1.3, extend the geometry hash, keep v2/default behavior, add focused geometry regression coverage and validate supported builds. This is the lowest-risk independently deliverable change.
2. **Metadata, Studio inspector and cooked representation:** implement validated geometry options, profile inheritance, safe field-level multi-editing, v3 loading/writing and ownership. Both new enable flags remain false by default. Ship GUI controls with their working compiler/runtime feature, not before it.
3. **Lossless shadow indices and object usage:** generate eligible LOD0 variants, add the Object `Auto`/`Original`/`Disabled` policy/API/bindings and scene persistence, expose it in Studio, select by object policy plus actual depth-material inputs and fall back safely. `Disabled` is included in this delivery and can be implemented before generated shadow buffers are ready. Preserve original triangles for enabled casting regardless of the main-view LOD. Measure directional cascades and spotlights, including alpha-cut and animated objects.
4. **Static discrete LODs:** generate three requested levels, store error/counts, implement per-instance/per-view selection and temporal handling. Report skipped/ineligible geometry explicitly.
5. **Measured extensions:** compact shadow/LOD vertex buffers without shadow triangle reduction, skinned main-view LOD simplification, tangent generation and compression, each with its own acceptance tests.
6. **Future extensions and separate research:** a hand-authored custom shadow mesh via a future Object `Custom` mode; meshlets, continuous clustered LOD and remeshing as separate research tracks. Do not couple them to the dependency upgrade.

The immediate recommendation is to proceed with step 1. Shadow geometry and LODs are useful follow-ups, but both require compiler **and** runtime changes; metadata alone cannot make the current pipeline consume them.
