# Color calibration between classic forward and forward AAA

Baseline recorded on 2026-12-28 for HARFANG 3.5.0 at `84cecbe`. The original comparison used a temporary Metal shader build. The runtime selector and Lua tool now reproduce the recorded chart without a separate shader build.

## Using the implementation

Rebuild the runtime, bindings and core assets together. Press **T** in [the AAA tutorial](../tutorials/scene_aaa.lua) to switch curves. The default constructor and existing `.aaa` files retain Reinhard. To select the classic display curve in Lua, keep final compositing enabled.

```lua
local config = hg.ForwardPipelineAAAConfig()
config.tone_mapping_operator = hg.FPAAATM_Linear
config.exposure, config.gamma = 1, 2.2
```

In C++ set `config.tone_mapping_operator = hg::FPAAATM_Linear`. The corresponding JSON property accepts `"linear"` or `"reinhard"`. The raw copy override still bypasses both gamma and tone mapping.

Run [the calibration tool](../harfang/tests/aaa_calibration.lua) from the repository root with the matching HARFANG module on the Lua search path. The asset root must contain the compiled `core/` folder. Choose separate output directories for each run.

```sh
lua harfang/tests/aaa_calibration.lua /path/to/compiled-assets /tmp/aaa-check verify
lua harfang/tests/aaa_calibration.lua /path/to/compiled-assets /tmp/aaa-fit fit
```

`verify` checks classic, Reinhard, linear and raw copy against fixed targets. `fit` also evaluates the gray anchor and both searches after verification. Inspect `run.txt`, `summary.csv`, `measurements.csv`, the captures and their absolute differences. On Metal the runtime selector reproduced every channel of all six recorded runs. The verification failed as expected with the original shader binaries.

## Recommended default

**Keep exposure at 1.0 and gamma at 2.2. Offer a linear display curve for new projects that need visual continuity with classic forward.** Retain Reinhard for projects that rely on highlight compression. Introduce the choice as an opt-in setting, then make the compatible profile the default for new projects once the [release checks](#release-checks) pass.

| Proposed profile | Operator before gamma | Exposure | Gamma | What the artist gets |
| --- | --- | ---: | ---: | --- |
| Forward Compatible | Linear with clipping at white | 1.0 | 2.2 | The classic response to a given linear RGB value on an ordinary RGBA8 target. |
| AAA HDR | Existing HARFANG Reinhard | 1.0 | 2.2 | The current AAA response, with visible differences between intensities above 1. |

Both profiles keep the HDR scene buffer. The comparison targets SDR presentation on an RGBA8 framebuffer. Exposure is a multiplier in the shader formula, expressed on a linear scale.

On a 48-patch chart, the linear trial matched 47 patch centers exactly. The remaining patch differed by one 8-bit code value. Adjusting exposure and gamma together with Reinhard left errors of up to 12 codes within the display range. On a textured scene the linear trial reduced the mean absolute RGB error from 16.34 to 8.73 codes. **Matching the display curve still leaves visible differences in lighting, reflections and shadows.**

## Why exposure and gamma alone fall short

For a nonnegative linear channel `x` on a uniform surface, let `E` be the positive exposure setting and `g` the gamma. With vignette off, the current paths produce the following normalized values before RGBA8 quantization.

```text
classic(x)        = clamp(x^(1/2.2), 0, 1)
AAA_Reinhard(x)   = clamp((x * E / (1 + x / E))^(1/g), 0, 1)
AAA_linear(x)     = clamp(x * E, 0, 1)^(1/g)
```

[Classic PBR](../core-package/core/shader/pbr_fs.sc#L287-L294) uses a power of 1/2.2. [AAA defaults](../harfang/engine/scene_forward_pipeline.h#L38-L56) already select the same gamma. [The compositor](../core-package/core/shader/compositing_fs.sc#L16-L24) first changes contrast with HARFANG's specific Reinhard formula. Exposure enters both its numerator and denominator. Gamma changes the slope near black, while the denominator compresses bright values progressively. A single pair cannot match the classic curve at all intensities.

With gamma fixed at 2.2, matching one gray level `x > 0` requires `E = (1 + sqrt(1 + 4x)) / 2`. This gives 1.155744 for 18% gray. It restores that patch to 117, while white only reaches 205. The [existing copy path](../core-package/core/shader/copy_fs.sc) selected by `use_tonemapping = false` also skips gamma. It cannot provide the proposed display response.

## Measured chart response

The top four rows contain the 32 grays used for fitting. The fifth row contains eight colors held out of the fit. The bottom row contains four more grays and four highlights at 1.25, 2, 4 and 8. Compare the right end of the bottom row to see the cost of clipping.

| Classic forward | AAA with current Reinhard settings |
| --- | --- |
| [![Classic chart with a bright gray ramp and four white highlight patches](img/aaa-calibration-chart-forward.png)](img/aaa-calibration-chart-forward.png) | [![Current AAA chart with darker midtones and four distinct highlights](img/aaa-calibration-chart-aaa.png)](img/aaa-calibration-chart-aaa.png) |
| **AAA with fitted exposure and gamma** | **AAA with the linear trial** |
| [![Fitted Reinhard chart with compressed whites and darker shadow patches](img/aaa-calibration-chart-joint.png)](img/aaa-calibration-chart-joint.png) | [![Linear AAA chart matching the classic patch interiors to one code value](img/aaa-calibration-chart-linear.png)](img/aaa-calibration-chart-linear.png) |

The table reports **GPU readbacks** in 8-bit RGB codes. Gray RMSE is the weighted root mean square error on the 32 fitted patches. Color MAE is the mean absolute error over the 24 held-out color channels. Maximum error covers all channels of patches 1–44. Highlights are reported separately because clipping to classic white is a poor measure of HDR quality.

| Run | Exposure | Gamma | Gray 0.18 | Gray 0.50 | White 1.00 | Gray RMSE | Color MAE | Max error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Classic reference | — | 2.2 | 117 | 186 | 255 | 0 | 0 | 0 |
| AAA current | 1.000 | 2.2 | 108 | 155 | 186 | 22.90 | 21.000 | 69 |
| [Match 18% gray](img/aaa-calibration-chart-anchor.png) | 1.155744 | 2.2 | 117 | 169 | 205 | 13.74 | 11.708 | 50 |
| [Fit exposure only](img/aaa-calibration-chart-fixed.png) | 1.326 | 2.2 | 125 | 183 | 225 | 8.66 | 8.875 | 30 |
| Fit both parameters | 1.521 | 1.823 | 118 | 188 | 243 | 3.53 | 2.125 | 12 |
| **Linear trial** | **1.000** | **2.2** | **117** | **186** | **255** | **0.12** | **0.000** | **1** |

The [measurement CSV](FORWARD_AAA_COLOR_CALIBRATION_MEASUREMENTS.csv) records the exact linear inputs and median RGB codes for every run. Its column groups are `forward`, `aaa`, `linear`, `anchor`, `fixed` and `joint`. Only patch 31, at 0.92, differed in the linear trial, reading 245 against 246. Above white, current AAA returned 195, 212, 230 and 242. The joint fit and linear trial both returned 255 for all four highlights. The fitted pair depends on the selected weights and sacrifices highlight detail. Keep it as a comparison case.

## Validation on a scene outside the fit

The [materials scene](../tutorials/resources/materials/materials.scn) uses the original camera, spot light, probe and textures. For this test only, the [single blended sphere](../tutorials/resources/materials/materials.scn#L896-L901) was made opaque in memory with alpha 1. This keeps the [transparent pass encoding defect](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md#measured-failure-and-reference) out of the comparison. No scene values entered the optimizer.

| Classic forward | AAA with current Reinhard settings |
| --- | --- |
| [![Classic forward with twelve opaque material spheres](img/aaa-calibration-materials-forward.png)](img/aaa-calibration-materials-forward.png) | [![Darker AAA spheres and background with the current Reinhard curve](img/aaa-calibration-materials-aaa.png)](img/aaa-calibration-materials-aaa.png) |
| **AAA with fitted exposure and gamma** | **AAA with the linear trial** |
| [![Fitted Reinhard on the opaque materials scene](img/aaa-calibration-materials-joint.png)](img/aaa-calibration-materials-joint.png) | [![Linear AAA restores brighter materials and retains the red reflection below the rusted metal sphere](img/aaa-calibration-materials-linear.png)](img/aaa-calibration-materials-linear.png) |

| Against the classic image | Mean absolute channel error | 95th percentile absolute error | Pixels with any channel at 255 |
| --- | ---: | ---: | ---: |
| Classic reference | 0 | 0 | 6.07% |
| AAA current | 16.34 | 47 | 0.00% |
| AAA joint fit | 10.20 | 33 | 5.01% |
| AAA linear trial | 8.73 | 30 | 5.79% |

These are full-frame RGB statistics, including edges, shadows and background. The orange and red spheres recover much of their brightness. The red reflection on the sphere above the red material remains visible in AAA. [Screen-space irradiance and reflections](../core-package/core/shader/pbr_fs.sc#L245-L260) change the lighting before compositing. Optimizing against these pixels would make exposure compensate for scene content.

## Reproducible Lua calibration

The experiment ran Lua 5.4 through the HARFANG 3.5.0 C++ SDK's embedded binding on Apple M3 Pro, macOS 14.1, Metal. A temporary host loaded the binding and checked the active backend. Lua created the scene, rendered, sampled the chart and fitted the parameters. Each configuration ran twice in independent processes. The paired PNGs and chart samples were identical. Other backends remain untested.

### Capture protocol

1. Build the [core package](../core-package/core) and [tutorial materials](../tutorials/resources/materials) under one asset root. The test used `assetc -api MTL -platform osx`. For the linear trial, duplicate the compiled assets and replace only `compositing.fsb`. Rebuild it from a temporary source copy that calls `LinearToneMapping` for all five samples in [`Sharpen`](../core-package/core/shader/compositing_fs.sc#L66-L82). The stock five calls use `SimpleReinhardToneMapping`.
2. Use a 768 × 576 backbuffer and a matching RGBA8/D24 offscreen target without MSAA or hardware sRGB conversion. Clear to black. Use the same camera and target dimensions for both paths. Start each run with fresh AAA history, fixed scene time and frame index zero.
3. Lay out eight columns and six rows of opaque boxes, each `0.94 × 0.94 × 0.02`. For zero-based column `c` and row `r`, use position `(c - 3.5, 2.5 - r, 0)`. Place the camera at `(0, 0, -6.01)` facing +Z with FOV `2 × atan(0.5)`, near 0.01 and far 100. Pass `true` for the FOV axis in `SubmitSceneToPipeline`.
4. Read the CSV in row order. Use texture-free `pbr.hps` with `uBaseOpacityColor = (0,0,0,1)`, `uOcclusionRoughnessMetalnessColor = (0,0.5,0,1)` and `uSelfColor = (input_r,input_g,input_b,1)`. The [shader adds emission after occlusion](../core-package/core/shader/pbr_fs.sc#L265-L271). Use the stock probe and BRDF map, no lights and no fog.
5. In AAA use half-resolution SSGI and SSR, sample count 2, zero bloom intensity, motion blur, depth-of-field focus length and vignette strength. Capture the chart at frame 15 with TAA weight 1. For the materials scene use frame 63 with TAA weight 0.1. Leave `sharpen` at 0.1 and `use_tonemapping` at true except for the raw copy check. Sharpening cancels on uniform patch interiors and can affect edges.
6. Follow [the capture tutorial](../tutorials/scene_capture_texture.lua#L16-L26) with `aa = 0`. Use the next view returned by [scene submission](../binding/bind_harfang.py#L1791-L1797) for `hg.CaptureTexture`. Wait until `hg.Frame()` reaches the returned ready frame before reading or reusing the picture. Reject invalid captures and time out after 32 additional frames.
7. For each patch take the per-channel median of a 16 × 16 square centered on `(48 + 96c, 48 + 96r)`, using offsets −8 through +7. Convert `Picture:GetPixelRGBA` channels to integer codes with `floor(255 × channel + 0.5)`. The measured spread in every sampled square was zero. Keep RGB for comparison and ignore framebuffer alpha.

### Fit and verify

The `aaa_calibration.lua` tool renders the classic reference once, solves the two searches on the CPU and renders the finalists. Fit the red channel of the neutral patches after checking channel equality. Give patches from 0.08 through 0.50 weight 4 and the others weight 1. Keep the eight colors, four extra grays and four HDR patches out of the fit. Freeze these weights before evaluating a new shader.

Save the following block as `fit.lua` alongside the CSV and run `lua fit.lua` from that directory with Lua 5.4. The solver uses floating-point predictions against measured classic codes. The results table uses the captured AAA codes, so its errors include quantization.

```lua
local f = assert(io.open("FORWARD_AAA_COLOR_CALIBRATION_MEASUREMENTS.csv"))
f:read("l")
local gray = {}
for i = 1, 32 do
    local v = {}
    for token in f:read("l"):gmatch("[^,]+") do v[#v+1] = tonumber(token) end
    assert(v[1] == i and v[5] == v[6] and v[6] == v[7])
    gray[i] = {x = v[2], target = v[5]}
end
f:close()

local function score(e, g)
    local err, total = 0, 0
    for _, p in ipairs(gray) do
        local w = (p.x >= 0.08 and p.x <= 0.50) and 4 or 1
        local y = 255 * math.min(1, (p.x * e / (1 + p.x / e)) ^ (1 / g))
        err, total = err + w * (y - p.target)^2, total + w
    end
    return math.sqrt(err / total)
end

local function fit(vary_gamma)
    local lo, hi = vary_gamma and 1800 or 2200, vary_gamma and 2600 or 2200
    local E, G, best = 0, 0, math.huge
    local function search(e0, e1, g0, g1, step)
        for e = e0, e1, step do
            for g = g0, g1, step do
                local s = score(e / 1000, g / 1000)
                if s < best then E, G, best = e, g, s end
            end
        end
    end
    search(500, 2000, lo, hi, 10)
    search(math.max(500, E-10), math.min(2000, E+10),
           math.max(lo, G-10), math.min(hi, G+10), 1)
    return E / 1000, G / 1000, best
end

print("Exposure only", fit(false))
print("Exposure and gamma", fit(true))
```

The expected pairs are `(1.326, 2.2)` and `(1.521, 1.823)`. Flag a minimum on a search boundary for review. The automation should write the candidate settings, renderer revision, backend, frame indices, patch values, weighted error, clipping counts, PNGs and absolute differences into a run directory. Keep source scenes and project settings read-only. Expose a verification mode that compares a fixed profile to approved samples without fitting again.

## Renderer and compatibility contract

1. **Keep the choice in final compositing.** Add a named tone mapping operator to `ForwardPipelineAAAConfig` and expose it to Lua. Use a separate value for each of `reinhard` and `linear`. Preserve the existing `use_tonemapping = false` raw copy override. Keep the HDR buffers and mesh shaders unchanged. A change to this setting must require no new pass, sampler or material variant.
2. **Apply the same curve to every sample.** One available slot is [`uAAAParams[2].z`](../harfang/engine/forward_pipeline.cpp#L194-L195), currently written as zero. Reserve zero for Reinhard and one for linear. Set it for every AAA view and document it in [the shader interface](../core-package/core/shader/forward_pipeline.sh#L36-L38). Use one helper in all five sharpen taps and the single-sample branch. Preserve alpha and depth. Guard the gamma input against negative values from sharpening and verify the effect on legacy edge pixels.
3. **Preserve authored looks.** Extend [AAA config loading and saving](../harfang/engine/scene_forward_pipeline.cpp#L43-L92) with an optional `tone_mapping_operator` key. Explicitly load Reinhard for old files without the key, even into a reused config. Round-trip the operator, exposure and gamma. Validate positive finite values and reject unknown operators with a diagnostic. Check custom compositors before assigning the spare component.
4. **Stage the default change.** Ship both profiles with the current constructor behavior first. Once qualified, new project templates should explicitly write Forward Compatible. Keep bare `ForwardPipelineAAAConfig()` calls backward compatible until a versioned SDK change is announced. Projects can recover the historical response by selecting AAA HDR with their original exposure and gamma.

## Release checks

| Check | Proposed acceptance criterion |
| --- | --- |
| Display response | Repeat each backend twice with independent histories. For Forward Compatible require at most one code of error per RGB channel on patches 1–44, matching black and white, a monotonic gray ramp and no neutral color cast. Investigate larger differences before changing the tolerance. |
| Highlight handling | Confirm clipping for the four HDR inputs in Forward Compatible and ordered, distinct values in AAA HDR at exposure 1. Verify that HDR scene data upstream of compositing is unchanged when switching profiles. |
| Test sensitivity | Run the current Reinhard settings as a negative control for the compatibility check. Fail on missing samples, stale readbacks, wrong patch order or non-finite inputs. A repeated fit must never conceal a regression in the selected default. |
| Scene coverage | Repeat the opaque materials shot, a dim interior and a sunlit exterior with a moving camera. Compare unclipped diffuse surfaces separately from specular highlights, SSR, SSGI and silhouettes. Review temporal stability and clipping before promoting a new default. |
| Transparency | Keep blended materials out of the fit. After the [pass context fix](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md#acceptance-tests), verify linear blending before TAA with both profiles, then inspect the displayed result. Classic blending in display space can still differ from AAA linear blending. |
| Migration | Check old and new `.aaa` files, save/load round trips, alternating views, Lua scripts, the raw copy path and a clean core package rebuild. Record the selected curve and exposure in [OpenPBR image comparisons](ROADMAP_OPENPBR_SHADER.md#2-measure-the-integrated-image). |

The current evidence covers a static chart and one static materials scene on Metal. The renderer and calibration tool are available for opt-in testing. Other backends, moving scenes and the project template change remain open.
