# Forward pipeline pass context for material shaders

Baseline recorded on 2026-12-28 for HARFANG 3.5.0 at `590f2f5`. The pass context and stock shader changes have since been implemented and [checked on Metal](#implementation-check). The original measurements and code links in the failure analysis refer to the baseline revision.

## Implementation check

The original mixed scene now produces pre-TAA RGB values of **0.25, 0.25 and 0.125** with and without tone mapping. The [copy output](img/forward-pass-aaa-copy-fixed.png) reads 64, 64 and 32. The [composited output](img/forward-pass-aaa-composited-fixed.png) reads 123, 123 and 94. The classic PNG matched the original byte for byte.

The [Blender comparison under direct light](ROADMAP_OPENPBR_SHADER.md#matched-direct-light) provides an independent check on the partially opaque tutorial mirror. AAA, Cycles and EEVEE agree on the median RGB of the central patch. Classic forward still blends gamma-encoded values and produces a darker result. Any change to that behavior needs a separate compatibility decision.

With `HG_BUILD_TESTS=ON`, build [`test_forward_color`](../harfang/tests/forward_color.cpp) and run it with the asset root containing the compiled `core/` folder. This graphical test submits classic, AAA and classic views on the same pipeline in one frame. It checks PBR and default, alpha and additive blending, a non-black destination, an HDR source above 1 and all four shadow combinations. The Metal run failed with the original shader binaries and passed after rebuilding the core package. Skinned draws, custom shader diagnostics and other backends still require qualification.

## Decision

Expose **which color pass is drawing the mesh** and **which RGB encoding its target expects** through one pipeline-owned `vec4` named `uForwardPass`. Set it for every rigid and skinned mesh draw in classic forward and forward AAA. Use it in `pbr.hps` and `default.hps`, and make the same helpers available to custom shaders.

**AAA transparent meshes must blend scene-linear RGB into the same HDR target as opaque meshes.** Keep their basic lighting variant. Preserve classic output, the ten forward configurations, the existing pass order and the material format.

This change can ship independently of [OpenPBR](ROADMAP_OPENPBR_SHADER.md#renderer-contract-for-milestones-13). The opaque OpenPBR milestones can proceed on the current renderer.

## Where the information is lost

[Scene collection](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene.cpp#L353-L366) routes a mesh to the transparent list when `GetMaterialBlendMode(*mat) != BM_Opaque`. A material with `BM_Alpha` and opacity 1 still takes this route. The renderer knows the list, but [program selection](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L520-L541) only uses the pipeline stage and shadow slots.

| Scene submission | Mesh list | Existing stage and configuration | Required RGB output | Implemented `uForwardPass.xy` |
| --- | --- | --- | --- | --- |
| [Classic](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L960-L997) | Opaque | `FPS_Basic` 1–4 | Legacy display encoding | `(1, 1)` |
| [Classic](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L1008-L1029) | Transparent | `FPS_Basic` 1–4 | Legacy display encoding | `(2, 1)` |
| [AAA](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L766-L792) | Opaque | `FPS_Advanced` 5–8 | Scene-linear HDR | `(1, 2)` |
| [AAA](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L815-L838) | Transparent | `FPS_Basic` 1–4 | Scene-linear HDR | `(2, 2)` |

In the baseline, [PBR](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/core-package/core/shader/pbr_fs.sc#L281-L295) and [default](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/core-package/core/shader/default_fs.sc#L227-L241) apply `pow(rgb, 1/2.2)` whenever the color variant lacks `FORWARD_PIPELINE_AAA`. Three rows share that basic variant. In the last row, the GPU blends encoded source RGB with linear destination RGB in [`aaa.frame_hdr_fb`](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L242-L246). TAA and bloom already receive the wrong values. [Final compositing](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/core-package/core/shader/compositing_fs.sc#L100-L120) then applies its own display transform. Switching to the [copy path](../core-package/core/shader/copy_fs.sc) leaves the blend error in place.

## Measured failure and reference

Three `pbr.hps` spheres emit the same linear gray over black. From left to right they use **opaque**, **alpha blending at 1.0** and **alpha blending at 0.5**. The first two should match. The third should contribute half the linear intensity of the first.

| AAA output | Current mixed scene | All-opaque reference |
| --- | --- | --- |
| Copy to RGBA8 | [![In AAA copy mode the center sphere is much brighter than the left one](img/forward-pass-aaa-copy.png)](img/forward-pass-aaa-copy.png) | [![Two equal gray spheres followed by a half-intensity sphere in copy mode](img/forward-pass-reference-copy.png)](img/forward-pass-reference-copy.png) |
| Tone mapping and gamma | [![The center sphere remains too bright after compositing](img/forward-pass-aaa-composited.png)](img/forward-pass-aaa-composited.png) | [![Composited reference with matching left and center spheres](img/forward-pass-reference-composited.png)](img/forward-pass-reference-composited.png) |

The reference uses three opaque materials with emissions `0.25`, `0.25` and `0.125`. It gives the expected **interior RGB** for this black background. It uses the unmodified renderer and cannot validate transparent edges, depth, velocity or destination alpha.

| Readback per RGB channel | Left | Center | Right |
| --- | ---: | ---: | ---: |
| Classic mixed scene, RGBA8 | 136 | 136 | 68 |
| **AAA mixed scene, RGBA16F before TAA** | **0.250000** | **0.532227** | **0.266113** |
| AAA opaque reference, RGBA16F before TAA | 0.250000 | 0.250000 | 0.125000 |
| AAA mixed scene, RGBA8 copy | 64 | 136 | 68 |
| AAA opaque reference, RGBA8 copy | 64 | 64 | 32 |
| AAA mixed scene, RGBA8 composited | 123 | 158 | 125 |
| AAA opaque reference, RGBA8 composited | 123 | 123 | 94 |

The center sample isolates the pass change at full opacity. Its value is within one half-precision step of `0.25^(1/2.2) ≈ 0.5325`. At half opacity over black, blending yields `0.5 × 0.532227 ≈ 0.266113`. The required linear result is `0.5 × 0.25 = 0.125`. Correcting gamma after blending cannot recover the two original contributions over an arbitrary background.

### Two additional checks

| Classic forward with `pbr.hps` | AAA copy with `default.hps` |
| --- | --- |
| [![In classic forward the opaque and fully opaque alpha-blended spheres match](img/forward-pass-classic.png)](img/forward-pass-classic.png) | [![In AAA both the alpha-blended and additive spheres are brighter than the opaque sphere](img/forward-pass-default-aaa-copy.png)](img/forward-pass-default-aaa-copy.png) |
| Same mixed scene. The left and center samples match at 136. Preserve this behavior. | Opaque, alpha and additive blending, all at full opacity. The pre-TAA samples are 0.250000, 0.532227 and 0.532227. All three should read 0.25 over black. |

The second check uses a fresh [`default.hps`](../core-package/core/shader/default.hps) material per sphere with no textures, `uDiffuseColor = uSpecularColor = (0, 0, 0, 1)` and `uSelfColor = (0.25, 0.25, 0.25, 1)`. The results reproduce the error with a second shader and a second blend mode.

### Reproduce the measurement

1. Compile [core](../core-package/core) and [materials](../tutorials/resources/materials) under one asset root with `assetc -api MTL -platform osx`. Load [`materials.scn`](../tutorials/resources/materials/materials.scn) through the C++ SDK. Keep `Camera`, `bricks`, `wood_planks` and `rocks`. Disable every other node, including the light and plane. Clear to black with alpha 1.
2. Set the camera position to `(0, 0, -2.25)`. Keep its lens. In the order above, place the spheres at x = −1, 0, 1 with y = z = 0, zero rotation and the original scale of 0.9. Use the horizontal FOV option of `SubmitSceneToPipeline`.
3. Create fresh `core/shader/pbr.hps` materials without textures. Set `uBaseOpacityColor = (0, 0, 0, alpha)`, `uOcclusionRoughnessMetalnessColor = (0, 0.5, 0, 1)` and `uSelfColor = (E, E, E, 1)`. [Zero occlusion removes lighting before emission is added](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/core-package/core/shader/pbr_fs.sc#L265-L271). For the mixed run use `E = 0.25` everywhere and the blend modes and opacities above. For the reference use `BM_Opaque` and alpha 1 everywhere. Update each material's program variant.
4. Render 16 frames at fixed scene time into 720 × 240 RGBA8 with D24, no MSAA and no hardware sRGB conversion. In AAA use half-resolution SSGI and SSR, sample count 2, TAA weight 1, exposure 1 and gamma 2.2. Set sharpening, motion blur, bloom intensity and depth-of-field focus length to zero. Run with `use_tonemapping` both off and on.
5. At frame 15 copy `aaa.frame_hdr` to an RGBA16F readback texture after `SFPP_Transparent` and before [TAA](https://github.com/astrofra/harfang3d/blob/590f2f560deb1729077d03785249c57f4bb15e7e/harfang/engine/scene_forward_pipeline.cpp#L840-L847). On Metal the probe scheduled a bgfx blit at the start of the next view. Also read the final RGBA8 target after submission. Wait for both readbacks. Sample `(160, 120)`, `(360, 120)` and `(560, 120)`. The PNGs contain final RGB only.

Two independent runs on Apple M3 Pro, macOS 14.1, Metal produced identical PNGs and, where captured, identical RGBA16F buffers for each case. Both AAA presentation modes produced the same PBR HDR samples. The mixed AAA runs loaded configurations 0, 5 and 1. Classic loaded 1. Other backends remain untested.

## Shader contract

Declare `uniform vec4 uForwardPass;` in the engine's [`forward_pipeline.sh`](../core-package/core/shader/forward_pipeline.sh). Reserve the name for the pipeline. Expose named helpers so shader authors can avoid numeric comparisons in their own code.

| Component | Values | Meaning |
| --- | --- | --- |
| `.x` | 0 unspecified, 1 opaque, 2 transparent | Actual mesh color list being submitted. Includes additive and other non-opaque blend modes. |
| `.y` | 0 unspecified, 1 legacy gamma, 2 scene-linear | RGB expected from the fragment shader before fixed-function blending. |
| `.zw` | Both zero | Reserved. |

- `ForwardPassIsOpaque()` and `ForwardPassIsTransparent()` test the role independently. Both return false for the neutral vector. A cutout on the opaque list remains opaque.
- `ForwardPassExpectsLinearRGB()` reads the encoding independently of the role. For an explicitly bound `(0, 0, 0, 0)` in a color variant, return true only when `FORWARD_PIPELINE_AAA == 1`. Assert on the CPU if the context is neither neutral nor one of the four defined color pairs.
- `ForwardEncodeRGB(linearRGB)` returns scene-linear RGB unchanged for linear output and applies the existing power function for legacy output. Preserve values above 1 in HDR. The legacy power function approximates display gamma and differs from the piecewise sRGB transfer function.

Use the helper at the final color write in each participating fragment shader.

```glsl
gl_FragColor = vec4(ForwardEncodeRGB(color), opacity);
```

Apply the helper once after lighting, emission and fog. Preserve input texture decoding, opacity, discard tests, blend factors, premultiplication conventions and depth state. Attribute configuration 0 and shadow configuration 9 keep their existing `FORWARD_PIPELINE_AAA_PREPASS` and `DEPTH_ONLY` branches, with a neutral context and no color conversion.

The renderer chooses the encoding from the submission path. A caller-supplied floating-point target in classic mode retains the classic convention. AAA always requests linear mesh output, including when the final step copies to the destination. Both [proposed display profiles](SPECS_FORWARD_AAA_COLOR_CALIBRATION.md#recommended-default) operate after blending and leave this requirement unchanged. A future classic linear-output option would need an explicit API decision.

## Implementation boundaries

1. **Allocate once per pipeline.** In [`forward_pipeline.cpp`](../harfang/engine/forward_pipeline.cpp#L454-L488), append `UV_ForwardPass` before `UV_Count` and a matching `MakeUniformSetValue("uForwardPass", Vec4::Zero)` after `uProbeData`. Keep the size assertion and the existing [destruction path](../harfang/engine/render_pipeline.cpp#L2617-L2628). Use an internal setter with named role and encoding values. Leave public enums and serialized assets unchanged.
2. **Scope the value to each color block.** In [`SubmitClassicScene`](../harfang/engine/scene_forward_pipeline.cpp#L1002-L1073) and [`SubmitAAAScene`](../harfang/engine/scene_forward_pipeline.cpp#L809-L885), set the table entry before drawing either mesh list. Cover both `DrawModelDisplayLists` and `DrawSkinnedModelDisplayLists`. Restore neutral on scope exit, including empty lists and early returns. The optional Gaussian insertion, shadow generators, attribute pass and post-processing stay outside these scopes. Keep shadow preparation const.
3. **Bind on every draw.** Update the existing value in `pipeline.uniform_values` in place. [Material binding](../harfang/engine/render_pipeline.cpp#L2040-L2082) precedes [pipeline uniform submission](../harfang/engine/render_pipeline.cpp#L1906-L1923). Preserve this order. A single bgfx uniform write at view setup cannot guarantee that every draw receives it. Avoid per-mesh allocation and process-wide mutable state.
4. **Update the two stock fragment shaders.** Replace only their final RGB conversion. Retain the [configuration definitions](../harfang/engine/forward_pipeline.cpp#L403-L425) and all feature flags. Keep screen-space lighting behind its existing compile-time guards. The [AAA attribute pass](../harfang/engine/scene_forward_pipeline.cpp#L690-L712) only covers opaque meshes. Selecting `FPS_Advanced` for a transparent surface could apply reflections and indirect lighting computed for the surface behind it.
5. **Ship matching assets.** Edit the canonical core package, synchronize [the tutorial copy](../tutorials/resources/core) with `cmake -DMODE=UPDATE -P tools/sync_core_package.cmake`, then run `cmake -P tools/sync_core_package.cmake` and rebuild affected assets. Audit independent shader copies under `physics-qa/assets` and `tutorials/resources/shaders` separately.

Pass identity belongs to submission. Inferring it from opacity, shadow flags, view numbers or `uAAAParams` breaks when materials, views or pipelines are reused. A material toggle would require callers to update or duplicate shared materials. Adding four AAA transparent shadow configurations would raise PBR from 320 to 448 compiled pairs per backend for a choice that is constant across the draw.

## Compatibility and rollout

| Combination | Expected behavior |
| --- | --- |
| Updated runtime with existing compiled shaders | Unchanged output, including the old transparent AAA behavior. Existing shaders can ignore the new uniform. |
| Updated runtime with rebuilt stock shaders | Corrected transparent AAA RGB. Classic color and opaque AAA shading retain their existing conventions. |
| Custom shader | Opt in through the shared helpers. Remove any manual compensation for AAA transparency when adopting the helper. Reserve `uForwardPass` for renderer use. |
| Low-level draw outside scene submission | Bind an explicit valid pair or the neutral vector to request the old color rule. An omitted uniform binding has no guaranteed value. |
| Rebuilt shader with an older runtime | Unsupported until verified. Distribute the runtime and rebuilt core assets together. |

Call out the visual change for projects that tuned transparent emission or tint around the old behavior. Keep the previous compiled shaders available for comparison and rollback. This work does not provide transparent G-buffer attributes, order-independent transparency, refraction or a physical transmission model.

## Acceptance tests

Use these checks for release qualification. The captures above retain the failing baseline alongside the implementation results.

| Check | Release criterion |
| --- | --- |
| Numeric regression | On the mixed fixture, every pre-TAA RGB channel is within `0.001` of `0.25, 0.25, 0.125` at the three centers, with either presentation mode. The current build must fail this test. On the recorded Metal setup, allow one code value per channel against the reference interiors and the classic baseline. |
| Blend semantics | Add an opaque emissive background of 0.1 linear. With source 0.25 and alpha 0.5, expect 0.175 before TAA. Test alpha 0 and 1, emission above 1, two overlapping layers and an additive material. Verify destination alpha and depth against each mode's original state. |
| Pass reporting | Use a diagnostic material that writes the role and encoding to distinct channels. Check all four table entries on rigid and skinned meshes, with no shadows, each slot alone and both slots. Include an opaque cutout where supported. Verify neutral values outside color scopes. |
| State isolation | Reuse the same pipeline and materials for classic → AAA → classic views in one frame and across frames. Repeat with empty lists and with Gaussian insertion. Check shadow maps, attribute buffers, draw order and view counts against the baseline. |
| Stock and custom shaders | Run the PBR fixture, the [default shader check](#two-additional-checks) and a custom shader using the same helpers. Check the [existing textured scene](ROADMAP_OPENPBR_SHADER.md#textured-materials-and-transparency) for indirect changes through bloom, reflections and temporal history. |
| Build and cost | Compile all ten configurations per supported backend. Keep PBR at 32 feature variants × 10 configurations = 320 vertex/fragment pairs per backend. Add no sampler, render target, view or draw. Measure CPU submission and GPU time on an unchanged scene and a transparency-heavy scene. Report the cost of the additional `vec4` binding and any backend limits. |

Qualify each backend separately and retain its mixed-scene captures and raw HDR samples.
