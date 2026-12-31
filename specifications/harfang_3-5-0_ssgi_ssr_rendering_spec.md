# HARFANG SSGI and SSR Rendering Improvement Specification

**Version:** 1.0  
**Date:** 2026-10-30  
**Status:** Proposed implementation specification; static source review, not a measured performance report.  
**Primary objective:** Improve the quality, stability, and GPU cost of the SSGI and SSR buffers while retaining HARFANG's bgfx rendering architecture.

## 1. Scope and evidence

This specification covers ray generation, hierarchical screen-space traversal, reduced-resolution attributes, temporal reconstruction, spatial denoising, upsampling, and buffer formats. Renderer-wide recommendations are retained in Appendix A as a separate backlog.

The reviewed snapshots are:

| Repository | Reviewed commit | Role |
| --- | --- | --- |
| [astrofra/harfang3d](https://github.com/astrofra/harfang3d/tree/7dd270895cdf42d061ae6aed413c82e30844ab3f) | `7dd270895cdf42d061ae6aed413c82e30844ab3f` | C++ orchestration and rendering resources |
| [harfang3d/harfang-core-package](https://github.com/harfang3d/harfang-core-package/tree/28a5de3278d8097eda070130be072c66529d6506) | `28a5de3278d8097eda070130be072c66529d6506` | Reference runtime shaders |

**Integration prerequisite:** Record which core shader package each application actually compiles and loads. The external core package and shader copies embedded in the engine repository are separate artifacts. Findings below apply to the inspected shader snapshot; they must be matched to the application's deployed assets before implementation.

Evidence labels:

- **Observed:** Directly visible in the reviewed source.
- **Inferred impact:** A likely consequence of the code; visual or timing validation is still required.
- **Proposed:** A design change, not an existing HARFANG capability or a verified speedup.

No percentage FPS improvement is promised. Reducing ray count does not proportionally reduce total frame time: traversal lengths, bandwidth, reconstruction cost, and GPU occupancy also matter.

## 2. Current implementation

| Stage | SSGI | SSR |
| --- | --- | --- |
| Default working resolution | Half width and half height | Half width and half height |
| Ray budget | `sample_count * sample_count` | `sample_count * sample_count` |
| Default count with `sample_count = 2` | Four rays per working pixel | Four rays per working pixel |
| Distribution | Polar-angle grid around the surface normal | Cone around the ideal reflection; spread driven by `roughness^2.5` |
| Intersection | Shared hierarchical depth traversal | Shared hierarchical depth traversal |
| Traversal cap at call site | 192 iterations per ray | 192 iterations per ray |
| Radiance source | Previous HDR frame; irradiance probe on miss | Previous HDR frame; radiance probe on miss |
| Temporal reconstruction | Velocity reprojection, neighborhood clamp, fixed blend weight | Same accumulation shader |
| Spatial reconstruction | Three separable a-trous iterations: six draw passes | No equivalent a-trous stage in the inspected submission path |
| Upsampling | Depth- and normal-aware upsample | Same upsample shader |

Sources: [C01], [C02], [C03], [C04], [C05], [C06], [C07].

At half width and half height, four rays per working pixel correspond to approximately one launched ray per full-resolution pixel for each effect. One ray per working pixel would reduce launched traversals by 4x at the same working resolution. This is a ray-work reduction, not a predicted 4x effect or frame speedup.

## 3. Priorities, risks, and implementation policy

Priority definitions:

| Priority | Meaning |
| --- | --- |
| P0 | Establish measurements or repair an observed correctness problem before evaluating new algorithms |
| P1 | Main quality/performance improvement; implement after the relevant P0 dependencies |
| P2 | Optional optimization whose benefit must be demonstrated by profiling |

Risk definitions refer to implementation and integration risk, not evidence confidence:

| Risk | Meaning |
| --- | --- |
| Low | Local change with a narrow regression surface and straightforward rollback |
| Medium | Changes buffer interpretation, sampling, or numerical behavior across several passes |
| High | Changes the estimator, temporal reconstruction, workload scheduling, or backend requirements |

Visual compatibility is evaluated separately. A correct HDR or sampling fix can intentionally change existing artwork. Keep comparison captures and explicit compatibility options where needed.

| ID | Work item | Priority | Risk | Main benefit | Dependencies |
| --- | --- | --- | --- | --- | --- |
| SS-00 | Reproducible baseline and GPU instrumentation | P0 | Low | Reliable decisions | None |
| SS-01 | Preserve SSGI HDR range | P0 | Low | Correct bright indirect lighting | SS-00 |
| SS-02 | Robust bases and invalid-hit handling | P0 | Medium | Remove orientation artifacts and false black reflections | SS-00 |
| SS-03 | Coherent reduced-resolution attributes and upsampling fixes | P0 | Medium | Cleaner silhouettes and stable motion | SS-00 |
| SS-04 | Repair temporal prerequisites and reset behavior | P0 | Medium | Correct history on spawning, resizing, cuts | SS-00 |
| SS-10 | Explicit independent ray budgets and bounded traversal | P1 | Medium | Predictable cost and useful quality controls | SS-02, SS-03 |
| SS-11 | Cosine-weighted diffuse sampling | P1 | Medium | Better diffuse estimate per ray | SS-01, SS-02, SS-10 |
| SS-12 | GGX VNDF reflection sampling | P1 | High | Material-consistent rough reflections | SS-02, SS-10; buffer contract review |
| SS-13 | Geometry-validated temporal reconstruction | P1 | High | Stable low-sample buffers, less ghosting | SS-03, SS-04 |
| SS-14 | Separate adaptive diffuse/specular denoisers | P1 | High | Preserve detail while reducing noise | SS-13 |
| SS-20 | Skip unproductive SSR rays; adaptive density | P2 | Medium to High | Lower ray workload | SS-12, SS-13, SS-14 |
| SS-21 | Buffer-format and bandwidth reduction | P2 | Medium | Lower memory traffic | SS-00, buffer-contract review |
| SS-22 | Compute tile lists, shared-memory filtering, optional SPD | P2 | High | Better scheduling and reuse | Profiling evidence; backend capability checks |

Each item must be independently switchable or revertible during evaluation. Do not combine correctness fixes, estimator changes, and performance optimizations into one unreviewable patch.

## 4. P0 requirements

### SS-00 — Baseline and instrumentation

Record CPU submission time, total GPU time, and per-stage GPU time for downsampling, Hi-Z generation, raw SSGI, raw SSR, temporal accumulation, spatial filtering, and upsampling. Use bgfx per-view statistics where supported; correlate the delayed GPU results with the appropriate frame [R01].

Capture median and p95 times over at least 300 measured frames after warm-up. Record GPU, driver, OS, backend, resolution, render scale, scene revision, shader revision, all effect settings, and VSync/frame-cap state. Compare identical camera paths and animation timing.

Add debug views for raw radiance, resolved radiance, confidence, history length, history rejection, variance, and traversal iterations. Instrumentation that changes shader cost must have a separate timing configuration.

**Acceptance:** A baseline capture and timing table can be reproduced on the target machine. Unsupported GPU timers are reported as unavailable rather than replaced by CPU timings.

### SS-01 — Preserve SSGI HDR

**Observed:** The final SSGI expression `(saturate(color) / 32.0) * 32.0` reduces to saturation in the range [0, 1] [C02].

Requirements:

- Preserve valid scene-linear HDR RGB throughout tracing and reconstruction.
- Handle confidence independently from RGB; confidence remains bounded to [0, 1].
- Reject NaN/Inf values explicitly. Treat finite extreme values through a documented firefly-control policy, preferably informed by local statistics.
- Do not replace the existing expression with another arbitrary clamp presented as an unbiased fix.
- Check feedback stability: the input HDR history already contains indirect lighting. Removing clipping may reveal energy or feedback problems that were previously hidden.

**Acceptance:** A bright emissive surface produces increasing raw SSGI radiance beyond 1 without invalid values. Existing content is reviewed for intentional brightness changes. Long static runs do not exhibit unexplained energy growth.

**Risk:** Low code complexity; medium visual compatibility risk for scenes tuned around the old clamp.

### SS-02 — Robust direction bases and invalid hits

**Observed:** SSGI constructs a tangent with `normalize(cross(n, X))`, which degenerates when the normal is parallel to X. SSR constructs unnormalized tangents around the reflection direction [C02, C03].

Use a robust orthonormal basis for valid input directions. Define behavior for cleared background pixels and invalid normals before attempting normalization. Test both axis-aligned and near-axis-aligned directions.

**Observed:** SSR can mark a black result as valid when the candidate intersection fails its normal/depth validation [C03]. Separate these cases:

1. Valid hit on an actually dark surface.
2. Rejected candidate intersection.
3. Ray leaving the screen.
4. Traversal budget exhausted.

Rejected candidates must not automatically become opaque black reflections. Decide whether to continue traversal or fall back, and expose the reason in a debug mode. An invalid sample must not contaminate neighboring valid reflections through filtering.

**Acceptance:** Rotating a test surface or camera does not collapse the sampling lobe. A rejected backface uses the defined fallback policy; a genuinely black visible surface remains black.

### SS-03 — Reduced-resolution consistency and upsampling

**Observed:** The downsample chooses normal/depth samples, while roughness and velocity remain sampled from the separate full-resolution `attr1` buffer [C01, C08]. These attributes can describe different surfaces at a silhouette.

Requirements:

- Select depth, normal, roughness, and velocity from the same representative source pixel for every low-resolution geometry sample.
- Preserve the selected source coordinate or offset if later passes require full-resolution lookup.
- Specify conversions between full-resolution UVs, working-buffer UVs, viewport offsets, and Hi-Z mip coordinates. Validate mixed SSGI/SSR resolutions explicitly.
- Correct the bilinear fallback typo in `aaa_upsample_fs.sc`: its second row uses `in10` where `in01` is expected [C07].
- Replace the fixed depth similarity scale with a documented depth-/slope-aware rule after establishing the baseline. The current `sigma_z = 0.02` is scene-scale sensitive [C07].
- Define border fetch behavior for odd sizes and viewport edges; integer texture fetches need explicit valid-coordinate handling.

**Acceptance:** Thin foreground objects against a distant wall do not inherit the wall's roughness or velocity. Test odd dimensions, nonzero viewport origins, half resolution, and any additional supported ratios. Unsupported combinations must be rejected clearly.

### SS-04 — Temporal prerequisites

Fix the comparison used instead of assignment in `Scene::FixupPreviousWorldMatrices()` [C10]. Fix the framebuffer dimensions initialized with `(rb_width, rb_width)` instead of width and height [C01].

Introduce an explicit history-valid state. Reset history on creation, camera cuts, invalid previous transforms, render-size changes, and changes to buffer interpretation or sampling contracts. Keep the radiance history used by SSGI/SSR separate from photographic post-processing: the inspected DOF branch overwrites the current TAA history target with bloom [C01].

**Acceptance:** New objects do not receive invalid initial motion vectors. Non-square custom targets work. The first frame after a reset uses valid current/fallback data rather than uninitialized history.

## 5. Buffer and radiometric contracts

Write down the meaning of every buffer before changing the estimator. In particular, distinguish incident radiance, diffuse irradiance, irradiance divided by pi, and BRDF-weighted outgoing radiance. They are not interchangeable.

| Data | Required meaning |
| --- | --- |
| Raw SSGI RGB | A documented diffuse-lighting estimate with normalization matching the material shader |
| Raw SSR RGB | A documented reflection estimate compatible with subsequent material BRDF application |
| Confidence | Availability/reliability of the screen-space estimate; not radiance or sample age |
| History length | Count or effective count of accepted temporal samples |
| Luminance moments | First and second moments for variance estimation |
| Optional hit distance | Reflection-specific guide; distinguish actual valid hit distance from a miss sentinel |

The current SSR shader already mixes probe fallback into its result, and the material shader mixes that result with the probe again using alpha [C03, C09]. Review this composition as one system; changing only alpha can change the fallback twice.

Choose one explicit policy:

- **Policy A:** Store a resolved estimate including fallback; do not apply the same confidence fallback again in the material shader.
- **Policy B:** Store screen-space-only radiance plus confidence; apply probe fallback once during composition.

For Policy B, filtering must preserve confidence correctly, for example by filtering confidence-weighted radiance and confidence separately, then reconstructing valid radiance where confidence is nonzero. Blindly blurring unassociated RGB with invalid black texels produces dark halos.

For SSGI, an irradiance probe is already convolved diffuse lighting. Sampling it as though it were unconvolved incident radiance can add another angular filtering step. Define its fallback role explicitly when introducing cosine-weighted sampling.

## 6. P1 tracing and sampling requirements

### SS-10 — Independent budgets and actual distance bounds

Replace the shared squared sample control with explicit ray counts. Proposed controls are conceptual, not existing APIs:

```text
ssgi_ray_count
ssr_ray_count
ssgi_max_distance
ssr_max_distance
ssgi_max_iterations
ssr_max_iterations
```

**Observed:** C++ passes `max_distance`, but the inspected shaders do not consume it; the traversal constructs a projected endpoint using a hard-coded length of 1000 [C04, C11]. Merely replacing that constant is insufficient: the marcher must stop at the projected endpoint or equivalent valid ray-parameter bound, not continue beyond it until leaving the screen.

Retain the existing hierarchical traversal initially. Avoid self-hits with a documented origin offset and thickness rule. Distinguish maximum distance, accepted surface thickness, and numerical bias. They solve different problems.

**Acceptance:** A test surface beyond the configured distance cannot be hit, including when the ray remains on screen. Rays near the near plane terminate safely. Budget exhaustion yields an explicit fallback status. Traversal heatmaps show the cost distribution.

### SS-11 — Cosine-weighted SSGI

Replace the polar grid with cosine-weighted hemisphere sampling around the robust surface basis. Use the existing animated noise infrastructure, with a documented mapping from pixel/frame/sample index to sample coordinates.

The estimator must include the appropriate cosine/PDF normalization. With cosine-weighted sampling, the diffuse irradiance estimator simplifies, but the factor of pi must remain consistent with HARFANG's probe preprocessing and material shader contract. Validate against a high-sample implementation of the same convention.

Start with one and two rays per working pixel at the existing half-width/half-height resolution. Keep a higher-sample reference mode. Increase rays on invalid history only after reconstruction works.

**Acceptance:** A diffuse test scene approaches the high-sample reference as accumulation increases, without orientation-dependent brightness drift. Compare equal ray counts before claiming improved efficiency.

### SS-12 — GGX VNDF SSR

Replace the heuristic cone with sampling of the GGX visible-normal distribution [R02]. Map perceptual roughness to the GGX parameter consistently with the material BRDF and prefiltered probe.

Do not apply a complete BRDF estimator inside SSR and then apply the same BRDF again during material shading. The buffer contract must specify the estimator and its weights, including the relation to the existing BRDF LUT [C09].

For the smooth limit, use a deterministic ideal reflection direction or a numerically stable equivalent. Preserve fine mirror detail. For rough reflections, evaluate variance, bias, and fallback continuity across a roughness ramp.

**Acceptance:** Reflections remain stable under camera rotation; a roughness ramp has no abrupt lobe changes; mirror detail is preserved. Compare a high-sample reference, the old algorithm, and the proposed algorithm at equal ray counts.

**Risk:** High because the estimator, fallback, and material composition are coupled. A mathematically correct sampler alone does not guarantee a correct integrated reflection result.

## 7. P1 reconstruction requirements

### SS-13 — Geometry-validated temporal accumulation

The current common accumulator reprojects using velocity, clamps history to neighboring colors, and blends with the TAA weight [C05]. Add:

- Previous geometry needed to validate depth and normal consistency in compatible coordinate systems.
- Explicit off-screen rejection and history-reset handling.
- History length and luminance moments.
- Independent SSGI and SSR accumulation settings.
- An adaptive history weight: reuse stable history; react quickly to disocclusions and changing lighting.
- A confidence-aware treatment of misses so that valid history does not persist indefinitely over missing geometry.

For specular reflections, validate more than receiver motion where possible. Reflected objects and highlights can move while the reflecting surface is stationary. Evaluate hit-distance or hit-position information and reflection-specific reprojection as a later refinement, not as a guarantee that surface velocity solves this case.

**Acceptance:** Disoccluded surfaces recover promptly; moving reflected objects do not leave persistent trails; stationary surfaces converge. Record noise and recovery time separately rather than judging a single still image.

### SS-14 — Effect-specific denoising

For SSGI, extend the existing a-trous filter with variance guidance and history-aware strength. Normal/depth edges must remain protected. Evaluate whether fewer iterations suffice on stable regions instead of always executing six spatial passes [C06]. SVGF provides the reference architecture for moments, variance, temporal reuse, and hierarchical spatial filtering [R03].

For SSR, add a specular-aware filter using roughness, confidence, depth/normal, and optionally hit distance. Avoid smoothing a mirror with the diffuse filter. A rough surface can tolerate a wider reconstruction footprint than a sharp mirror [R04].

The denoiser's extra textures and passes must be included in the effect budget. Do not claim that fewer rays make a faster solution if the reconstruction costs more than the saved traversal time.

**Acceptance:** At reduced ray count, the reconstructed sequence meets an agreed noise/detail/ghosting target and has a lower total effect time than the baseline, or explicitly provides a quality gain at a comparable budget.

## 8. P2 performance options

### SS-20 — Adaptive SSR work

First add inexpensive rejection: background, invalid geometry, and materials whose reflection contribution is negligible. For very rough surfaces, evaluate a smooth transition to the correctly prefiltered probe.

Then evaluate one ray per output pixel for mirrors and reduced sampling density for rough reflections, with reconstruction of untraced pixels. Variance or invalid history can increase local sampling. Never reduce density without defining how missing samples are reconstructed.

AMD SSSR provides an implementation reference for roughness classification, variance-guided density, ray lists, and denoiser tile lists [R05]. Start with simple shader early-outs; compacted compute queues are a separate optimization.

### SS-21 — Bandwidth

Test changing the downsampled color from RGBA32F to RGBA16F [C08]. This halves that texture's storage per texel, not total rendering bandwidth or effect time. Verify the supported HDR range and all backend format requirements.

Consider smaller dedicated history metadata formats after defining precision requirements. Keep confidence available if considering an RGB-only radiance format. Do not globally reduce Hi-Z precision without near/far-range and thin-geometry tests.

### SS-22 — Compute and depth-pyramid scheduling

Only after profiling, evaluate compacted ray lists, indirect dispatch, coherent tile scheduling, and shared-memory filtering. bgfx abstraction does not guarantee that every advanced shader feature is available on every intended backend.

AMD SPD is a reference for reducing depth-pyramid dispatch overhead [R06]. HARFANG currently builds a min/max hierarchy; a replacement must preserve the required reduction semantics and thickness behavior. A min-only implementation is not automatically equivalent.

**Acceptance:** Measure the complete path on every supported target backend. Preserve a portable fallback. Reject changes that improve one GPU while silently breaking another required platform.

## 9. Initial experimental configuration

These are comparison presets, not production defaults or promised quality levels:

| Preset | Working size | SSGI rays | SSR rays | Reconstruction |
| --- | --- | --- | --- | --- |
| Baseline | Existing half width/height | Four | Four | Existing code |
| Corrected baseline | Same | Four | Four | P0 fixes only |
| Sampling comparison | Same | Four, new distribution | Four, new distribution | Same reconstruction where compatible |
| Low-sample prototype | Same | One or two | One | Validated temporal history plus effect-specific filtering |

Do not simultaneously lower resolution, reduce rays, shorten traversal, and change the denoiser in the first comparison. Isolate effects before combining them.

## 10. Validation and release gates

### Required scenes

| Scene | Main failure modes |
| --- | --- |
| Axis-aligned normals and rotating camera | Degenerate bases, orientation-dependent lobe width |
| Thin foreground mesh against distant wall | Attribute mismatch, light leaks, upsample halos |
| HDR emissive source with diffuse receivers | Clipping, fireflies, indirect-energy drift |
| Mirror and roughness ramp | Specular detail, incorrect weighting, abrupt probe transitions |
| Moving object reflected in a stationary floor | Reflection history mismatch and ghosting |
| Camera cut, spawned objects, resizing | Invalid history and motion vectors |
| Odd-sized and offset render targets | Border fetches, coordinate conversion, aspect ratio |
| Off-screen reflected object | Fallback stability and the known limits of screen-space data |

Use deterministic camera/animation playback and reproducible noise seeds for A/B tests. A high-ray-count screen-space reference is useful for sampling/filtering evaluation but cannot validate off-screen visibility or establish full light-transport ground truth.

### Required report per milestone

- Source/shader commits and configuration.
- Raw and reconstructed buffer captures, plus a movement sequence.
- Median and p95 GPU stage times; complete frame time for context.
- History rejection, sample counts, traversal status, and iteration distribution.
- Visual compatibility changes and known limitations.
- Backend coverage, rollback switch, and a pass/fail conclusion.

**Gate A — Correctness:** P0 acceptance checks pass; no unexplained NaN/Inf, invalid accesses, or history contamination.

**Gate B — Estimator:** New distributions match their documented normalization and converge toward the appropriate high-sample reference.

**Gate C — Quality/performance:** The low-sample path provides a demonstrated improvement on the target workload after including denoising cost. If it only improves quality, report that tradeoff explicitly.

**Gate D — Portability:** Intended bgfx backends pass the same functional scenes. Unsupported features have a tested fallback.

## 11. Recommended implementation sequence

1. Baseline and asset-version manifest; enable debug buffers and per-stage timing.
2. P0 correctness fixes, each isolated and captured.
3. Independent ray budgets and actual distance termination.
4. Geometry-validated history, followed by effect-specific filtering.
5. Cosine SSGI and GGX VNDF SSR, evaluated independently at equal ray counts.
6. One-/two-ray experiments at unchanged resolution; tune reconstruction.
7. Adaptive SSR density and bandwidth changes when profiling supports them.
8. Advanced compute scheduling or pyramid generation only if still justified.

SS-11/SS-12 can be developed before reconstruction, but low-sample production evaluation must wait for SS-13/SS-14. Keep the corrected high-sample mode as a diagnostic reference.

## Appendix A — Wider renderer backlog from the initial review

These items are outside the focused SSGI/SSR implementation, except for the temporal prerequisites explicitly included above.

| Item | Suggested priority | Risk | Relationship to this specification |
| --- | --- | --- | --- |
| Truly skip disabled bloom, motion blur, SSR, and SSGI passes | P1 | Medium | Makes effect comparisons and quality presets meaningful; manage all dependent textures/passes |
| Preserve useful prepass depth in the opaque pass | P2 | Medium | Potentially reduces shading overdraw; requires identical geometry/deformation/alpha-cut behavior |
| Frustum culling for skinned meshes and shadow passes | P1 for character-heavy scenes | Medium | Independent CPU/GPU saving; use animation-safe bounds |
| Pre-resolved material bindings, rigid instancing, cached skinning palettes | Profile-driven P2 | Medium to High | Reduces scene-submission and repeated-transform costs |
| Review PBR energy split and compositing/color handling | P1 for material correctness | Medium to High | The inspected material shader derives `kD` from an already-lit specular value; validate the full BRDF and HDR path |

Sources: [C01], [C09], [C12], [C13], [R07]. These items must not be used to attribute a frame-time gain to the SSGI/SSR algorithm when they were changed concurrently.

## Sources

### Reviewed source code — immutable snapshots

- **[C01] Scene orchestration and AAA resources.** SSGI/SSR ordering, shared attributes, accumulation, filtering, post-process history targets, and custom framebuffer dimensions. [scene_forward_pipeline.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/scene_forward_pipeline.cpp)
- **[C02] SSGI sampling and output.** Hemisphere construction, squared sample budget, 192-iteration call, probe fallback, and HDR saturation. [ssgi_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/ssgi_fs.sc)
- **[C03] SSR sampling and output.** Heuristic roughness cone, tangent construction, invalid-hit behavior, fallback and alpha. [ssr_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/ssr_fs.sc)
- **[C04] Shared hierarchical traversal.** Projected endpoint, hard-coded length, mip traversal, termination and hit conversion. [hiz_trace.sh](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/hiz_trace.sh)
- **[C05] Common temporal accumulation.** Velocity reprojection, four-neighbor clamp and fixed blend. [temporal_accumulation_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/temporal_accumulation_fs.sc)
- **[C06] Spatial filtering.** [aaa_blur.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/aaa_blur.cpp) and [a_trous_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/a_trous_fs.sc)
- **[C07] Bilateral upsample.** Fixed depth scale, normal weights and bilinear fallback. [aaa_upsample_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/aaa_upsample_fs.sc)
- **[C08] Reduced-resolution resources and selection.** [downsample.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/downsample.cpp) and [aaa_downsample_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/aaa_downsample_fs.sc)
- **[C09] Material integration.** Probe and screen-space composition, split-sum BRDF, diffuse/specular energy split. [pbr_fs.sc](https://github.com/harfang3d/harfang-core-package/blob/28a5de3278d8097eda070130be072c66529d6506/shader/pbr_fs.sc)
- **[C10] Previous transform initialization.** `Scene::FixupPreviousWorldMatrices()`. [scene.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/scene.cpp#L296)
- **[C11] AAA parameter upload.** `max_distance` is transmitted in `uAAAParams`. [forward_pipeline.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/forward_pipeline.cpp#L183)
- **[C12] Submission and material bindings.** [render_pipeline.cpp](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/render_pipeline.cpp#L2035)
- **[C13] AAA defaults and configuration.** [scene_forward_pipeline.h](https://github.com/astrofra/harfang3d/blob/7dd270895cdf42d061ae6aed413c82e30844ab3f/harfang/engine/scene_forward_pipeline.h)

### Primary technical references

- **[R01] bgfx API reference.** `BGFX_DEBUG_PROFILER`, `Stats`, `ViewStats`, and GPU timer frequencies. [Official documentation](https://bkaradzic.github.io/bgfx/bgfx.html)
- **[R02] Eric Heitz, 2018, revised 2019. Sampling the GGX Distribution of Visible Normals.** JCGT 7(4), 1–13. VNDF derivation and compact reference code. [Paper page and sample code](https://jcgt.org/published/0007/04/01/)
- **[R03] Christoph Schied et al., 2017. Spatiotemporal Variance-Guided Filtering: Real-Time Reconstruction for Path-Traced Global Illumination.** Temporal moments, variance, and hierarchical filtering. This supports the reconstruction architecture; its published timing is not a HARFANG performance prediction. [NVIDIA research page](https://research.nvidia.com/labs/rtr/publication/schied2017spatiotemporal/)
- **[R04] AMD FidelityFX Denoiser.** Reflection-specific spatiotemporal denoising reference. [Official documentation](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/denoiser/)
- **[R05] AMD FidelityFX Stochastic Screen-Space Reflections.** Hierarchical traversal, roughness classification, blue noise, adaptive ray density, and denoising. Use as an algorithm/source reference; integration into HARFANG/bgfx is a separate engineering task. [Official documentation](https://gpuopen.com/manuals/fidelityfx_sdk/techniques/stochastic-screen-space-reflections/)
- **[R06] AMD FidelityFX Single Pass Downsampler.** Optional depth-pyramid scheduling reference. [Official source repository](https://github.com/GPUOpen-Effects/FidelityFX-SPD)
- **[R07] Google Filament rendering documentation.** BRDF, image-based lighting, roughness conventions, and energy conservation. [Official documentation](https://google.github.io/filament/main/filament.html)

External implementations are references, not assumed dependencies. Check their licenses and actual shader/backend requirements if code is incorporated. No hardware ray tracing is required for the screen-space changes described here.
