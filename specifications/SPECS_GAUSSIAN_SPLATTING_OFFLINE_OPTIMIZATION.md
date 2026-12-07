# Native command-line Gaussian optimization: Saari feasibility study

Implementation follow-up: the external GaussSimplify tool, AssetC cooking and Studio import transforms are now available; see [GSPLAT_COOKING_IMPLEMENTATION.md](GSPLAT_COOKING_IMPLEMENTATION.md). The Astrofra fork now improves merge ranking and projected coverage: see [GSPLAT_FORK_QUALITY.md](GSPLAT_FORK_QUALITY.md) for newer measurements. The measurements below are the historical upstream baseline, not the current fork's results.

Date: 2026-12-07. HARFANG baseline: `8af48ee` (`gsplat-editor`).

## Decision

**A CPU-only C++ command-line toolchain is feasible, including on Apple Silicon.** It can consume the existing Saari SPZ, reduce the number of Gaussian primitives, and produce ordinary HGS2 assets for the current renderer. Offline reduction does not require extending the forward pipeline or changing the scene component.

The difficult requirement is preserving appearance. A Gaussian carries position, anisotropic covariance, opacity and directional color; treating it as an ordinary colored point loses information. Reducing the count is generally lossy. “Visual integrity” should mean passing agreed image and motion checks over an intended viewing envelope, rather than promising identical output from every possible camera.

This study includes a native C++ build and actual Saari reductions, followed by HARFANG/Metal image comparisons. The tested merger is much better than the existing midpoint sampler at the same count, but **does not yet satisfy a strict visual-preservation requirement**. The recommendation is a HARFANG CPU reduction module with appearance-aware merge selection, followed by render-based validation. Start with **1,048,576 splats**, then investigate approximately 650,000; do not make a 250,000-splat deliverable the initial quality promise.

## What Saari contains

The inspected input is [`saari-probe.spz`](../tutorials/resources/gaussian_splatting/source/saari-probe.spz), not the already reduced preview profile. The inspection and experiments are recorded in [the measurement file](GSPLAT_OPTIMIZATION_FEASIBILITY_MEASUREMENTS.json).

| Property | Inspected value |
|---|---:|
| Source file size | 38,221,014 bytes |
| SHA-256 | `34b352905666508d92d19f5d97b7168588985177bb7992792c0d89f22bc77739` |
| SPZ version / position fractional bits | 3 / 12 |
| Gaussian count | 1,307,339 |
| Spherical harmonics | SH3: DC plus 15 directional coefficients per color channel |
| Antialiasing flag | Enabled |
| Expanded HARFANG canonical data | 397,431,056 bytes, approximately 379.02 MiB |
| Splats with opacity below 0.01 | 0 |
| Splats with opacity below 0.05 | 22,013, approximately 1.68% |
| Splats with opacity below 0.10 | 70,474, approximately 5.39% |
| Median opacity | Approximately 0.882 |

The tutorial resource directory supplies the SPZ and its import metadata, but no calibrated training images or camera dataset. The existing guide mentions a matching PLY checksum; that PLY is not present beside this SPZ. An original PLY could avoid SPZ's prior quantization, but is not required for the proposed first stage.

Saari mixes an island, small distant features, surface detail and a broad sky shell. These deserve separate quality checks. Spatially isolated or low-opacity splats cannot automatically be classified as unwanted noise: they may supply sky coverage, thin features or accumulated transparency. Opacity pruning alone cannot deliver a large safe reduction here.

The current [`gsplatc`](../tools/gsplatc/main.cpp) calls native import and HGS2-writing APIs. Its `--max-count` performs evenly spaced midpoint selection in source order. It does not merge covariance or recover opacity. The existing preview profile also lowers SH to degree 1, so it must not be used as the input or quality reference for a count-only study. [Current conversion behavior](../tutorials/GAUSSIAN_SPLATTING.md#conversion-budgets-and-storage).

## A meaningful memory target before aggressive reduction

The current SH3 model costs 304 bytes per Gaussian on the GPU. Scratch storage rounds the submitted count up to a power of two. At Saari-sized capacities, the implementation accounts for 190 scratch bytes per padded slot. Consequently a modest count reduction can cross a useful allocation boundary. [Native allocation code](../harfang/engine/gaussian_splat.cpp).

| Retained splats | Retained fraction | Sort capacity | Model + scratch, MiB |
|---|---:|---:|---:|
| 1,307,339 | 100% | 2,097,152 | 759.02 |
| **1,048,576** | **80.21%** | **1,048,576** | **494.00** |
| 980,504 | 75% | 1,048,576 | 474.26 |
| 653,670 | 50% | 1,048,576 | 379.51 |
| 326,835 | 25% | 524,288 | 189.76 |
| 250,000 | 19.12% | 262,144 | 119.98 |

These are accounting estimates for one SH3 instance and a fresh render context, excluding other assets, render targets, driver overhead and CPU data. The full, 1,048,576 and half-count estimates were also reported by the native submissions in this study. They are not frame-rate predictions. The renderer retains larger scratch allocations for reuse; changing to a smaller asset in an existing large context may not immediately release that memory. Multiple visible instances increase aggregate scratch requirements even when they share model storage.

Larger merged splats can increase pixel overdraw, offsetting gains from fewer primitives. Count, memory, rendering time and file size must therefore be measured independently.

## Existing approaches and their fit

The references below were inspected on the study date. Their published quality claims are not treated as Saari measurements.

| Approach | Fit for this project | Principal limitation |
|---|---|---|
| Existing `gsplatc --max-count` | Available baseline, native CLI | Drops primitives without preserving their contribution |
| meshoptimizer point simplification | Useful for explicit point previews or sampling support | Does not merge Gaussian covariance, opacity and directional radiance |
| NanoGS | Directly relevant research on training-free CPU merging | Its published browser code is not a permissively licensed C++ library |
| GaussSimplify | Existing C++17 CLI; successfully built and exercised below | GPL family license; audited merge ranking is spatial distance only |
| PlayCanvas SplatTransform | Permissive source and useful comparison algorithms | TypeScript implementation; a C++ port needs renderer-contract adaptation |
| LightGaussian / PUP 3D-GS | Relevant if quality requires pruning plus recovery/refinement | Research training pipelines rather than a small portable C++ asset processor |

**meshoptimizer.** The current HARFANG preview uses the pinned v0.17 position-only simplifier. The v1.3 point API can consider colors, but returns a subset of input points rather than new Gaussian primitives. It does not solve the opacity/covariance problem. The [meshoptimizer upgrade plan](SPECS_MESHOPTIMIZER_UPGRADE.md) remains useful separately. [Upstream point API](https://github.com/zeux/meshoptimizer/blob/v1.3/src/meshoptimizer.h).

**NanoGS.** The paper describes local graph construction and progressive Gaussian merging without calibrated images or post-training optimization. It supports the feasibility of a CPU approach, but does not establish a safe reduction ratio for Saari. The inspected public implementation is a browser application at `5329d9901041b07ecb7ea31b554ce0ee417d0f21`; its repository license is CC BY-NC 4.0. Use the paper as a research reference, and resolve reuse rights before incorporating its code into a product. [Paper](https://arxiv.org/html/2603.16103v3), [implementation](https://github.com/RongLiu-Leo/NanoGS/tree/5329d9901041b07ecb7ea31b554ce0ee417d0f21), [license](https://github.com/RongLiu-Leo/NanoGS/blob/5329d9901041b07ecb7ea31b554ce0ee417d0f21/LICENSE).

**GaussSimplify.** Revision `ef09e73907df959767902fd2d2b7a2e5a49c59a8` supplies a C++17 executable, SPZ/PLY I/O through GaussForge, kNN pair merging, SH retention and region weights. Source files identify GPL-3.0-or-later. Although the README describes OpenMP as optional, its native CMake configuration requires it; the local build used the installed Homebrew `libomp`. This is a working external evaluation tool, not a dependency decision for HARFANG's distribution. [README](https://github.com/3dgscloud/GaussSimplify/blob/ef09e73907df959767902fd2d2b7a2e5a49c59a8/README.md), [build configuration](https://github.com/3dgscloud/GaussSimplify/blob/ef09e73907df959767902fd2d2b7a2e5a49c59a8/CMakeLists.txt).

Its audited pair cost is Euclidean distance, optionally biased by region weights. Merging uses weighted covariance/position and SH averages, with opacity combined by probabilistic union. Color and SH differences do not rank the candidate pairs. This is materially different from an appearance-aware optimizer, and motivates testing rather than accepting its preservation claim. [Merge implementation](https://github.com/3dgscloud/GaussSimplify/blob/ef09e73907df959767902fd2d2b7a2e5a49c59a8/src/simplify_merge.cpp).

**SplatTransform.** Revision `6a750f9a468ec3560a86a37d137d4132f6167938` provides count reduction and adaptive decimation under MIT terms. It is an algorithm/reference candidate for a native port, not itself the requested C++ executable. The adaptive path scores geometry and DC-colored field error; higher SH is carried through merging but not scored there. Its uniform path considers full SH. Benchmark both ideas on Saari rather than assuming “adaptive” automatically preserves directional appearance. [CLI](https://github.com/playcanvas/splat-transform/blob/6a750f9a468ec3560a86a37d137d4132f6167938/README.md), [adaptive cost](https://github.com/playcanvas/splat-transform/blob/6a750f9a468ec3560a86a37d137d4132f6167938/src/lib/decimate/edge-cost-cpu.ts), [priority implementations](https://github.com/playcanvas/splat-transform/blob/6a750f9a468ec3560a86a37d137d4132f6167938/src/lib/decimate/priority.ts), [license](https://github.com/playcanvas/splat-transform/blob/6a750f9a468ec3560a86a37d137d4132f6167938/LICENSE).

One specific porting issue is that its merge representation can retain opacity above one. HARFANG's canonical input requires opacity in [0,1]. A direct translation followed by silent clamping changes the intended result. Use a compatible merge rule, reject unsupported merges, or explicitly evaluate another representation; no runtime-format extension is proposed for the first version. [Merge representation](https://github.com/playcanvas/splat-transform/blob/6a750f9a468ec3560a86a37d137d4132f6167938/src/lib/decimate/moment-match.ts), [HARFANG validation](../harfang/engine/gaussian_splat_data.cpp).

**Training/refinement approaches.** LightGaussian includes pruning/recovery, SH distillation and quantization as distinct operations. PUP uses sensitivity-based pruning and repeated refinement, with a CUDA implementation. They are worthwhile quality references if source views become available, but reproducing their full pipeline in portable C++ would be a separate, much larger project. Rendering synthetic supervision from the original asset is possible, but would preserve that asset's errors and still require an optimization system. [LightGaussian](https://github.com/VITA-Group/LightGaussian), [PUP paper](https://openaccess.thecvf.com/content/CVPR2025/papers/Hanson_PUP_3D-GS_Principled_Uncertainty_Pruning_for_3D_Gaussian_Splatting_CVPR_2025_paper.pdf).

## Native experiment performed for this study

GaussSimplify was built locally with CMake/Ninja, Apple Clang, Release settings and OpenMP. GaussForge was pinned by its build to v0.5.5 (`2ad4a38557dd47d130fd8717971e230a18ff9a72`). No third-party code was added to HARFANG.

Two reductions were run from the original SPZ, with **opacity pruning disabled**, SH3 retained and eight OpenMP threads. A ratio-1 round trip checked the external import/export path. The current native midpoint sampler supplied an equal-count negative baseline.

### Interchange corrections and comparison conditions

GaussForge preserves the input antialias metadata internally, but its PLY writer does not emit it in the header. Each generated experimental PLY received `comment postshot.anti_aliasing=1` before import by `gsplatc`. This correction was limited to generated files. Without it, a comparison would mix simplification error with a rendering-mode change. [Audited PLY writer](https://github.com/3dgscloud/GaussForge/blob/v0.5.5/src/io/ply_writer.cpp).

All HGS assets used float32 storage for this experiment, avoiding additional HGS quantization. They retained source-space positions. The same transform, derived from the **original complete bounds**, was applied to every candidate: centering, uniform scale `0.0061123380887005314`, then the tutorial's -90-degree X rotation. Independently normalizing each reduced output would change camera alignment and invalidate the comparison.

HARFANG rendered six fixed perspective poses to a 1280×720 RGBA8 target on Metal, with SH3, antialiasing and the same 256-pixel radius cap. Four poses sample the existing benchmark route; two change distance. The farther pose deliberately stresses the sky shell and may fall outside the intended application navigation envelope. A new render-data context was used for each asset. The reference is the full imported SPZ rendered by HARFANG, not ground-truth photographs.

### Results

| Candidate | Count | CLI wall time | Peak RSS | Pooled RGB PSNR | Worst pose PSNR |
|---|---:|---:|---:|---:|---:|
| External round trip, no reduction | 1,307,339 | 1.09 s | 1.31 GiB | 97.95 dB | 96.75 dB |
| GaussSimplify, sort-capacity target | 1,048,576 | 3.56 s | 1.44 GiB | 32.22 dB | 28.91 dB |
| GaussSimplify, approximately half | 653,670 | 4.83 s | 1.37 GiB | 28.09 dB | 23.15 dB |
| Current midpoint sampler, same count | 653,670 | Not timed | Not measured | 18.86 dB | 17.87 dB |

CLI times include input and output and are **single runs**, not a controlled throughput benchmark. No optimized-candidate GPU frame-rate measurement was performed. Pooled PSNR uses the mean RGB squared error over all six equal-sized captures, followed by conversion to decibels; it is not the average of per-image dB values. These are RGB8 screenshot metrics, not linear-light HDR or perceptual scores. Detailed poses, parameters, per-view errors and file sizes are in [the JSON record](GSPLAT_OPTIMIZATION_FEASIBILITY_MEASUREMENTS.json).

The round trip is effectively identical at this capture precision, which isolates the substantial reduction errors from basic interchange problems. Visual inspection of the island view shows softened texture/detail after merging. The sky-shell stress view shows stronger changes in coverage and contours. The half-count merger substantially outperforms midpoint selection, but those changes prevent describing it as visually intact. Even the milder target requires a better selection policy and an agreed viewing envelope.

Count reduction also does not imply the same file-size ratio. The full float32 HGS is approximately 78.25 MiB, while the half-count merged HGS is approximately 61.65 MiB. Newly averaged floating-point attributes compress differently. These sizes must not be compared directly to the tutorial's quantized HGS delivery asset.

### Reproduction outline

The following are commands for the **existing external tool**, run in an isolated build directory. Keep the revision pinned and use the exact source identified above:

```sh
git clone https://github.com/3dgscloud/GaussSimplify.git GaussSimplify
git -C GaussSimplify checkout ef09e73907df959767902fd2d2b7a2e5a49c59a8
cmake -S GaussSimplify -B gauss-build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF \
  -DOpenMP_ROOT=/opt/homebrew/opt/libomp
cmake --build gauss-build --target gauss_simplify --parallel 8

OMP_NUM_THREADS=8 ./gauss-build/gauss_simplify saari-probe.spz saari-1m.ply \
  --target 1048576 --prune-threshold 0 --sh-degree 3 --verbose
OMP_NUM_THREADS=8 ./gauss-build/gauss_simplify saari-probe.spz saari-half.ply \
  --ratio 0.5 --prune-threshold 0 --sh-degree 3 --verbose
```

For matching image comparisons, restore the PLY antialias comment, import with `gsplatc --storage float32` without per-output normalization, and apply the fixed source transform and poses in the measurement record. The local generated files, native executable, conversion logs, capture script and images are under `../build/gsplat-optimization-study/`. They are experimental outputs, not replacements for tutorial resources.

## Recommended HARFANG design

### A CPU library shared by the compiler and command-line tooling

Reuse [`GaussianSplatData`](../harfang/engine/gaussian_splat_data.h), its SPZ/PLY readers, validation and HGS2 writer. Add a reduction operation between import and serialization:

```text
source SPZ / PLY
    -> existing strict importer, full count and SH3
    -> optional fixed normalization using the complete source bounds
    -> CPU Gaussian reduction with error constraints
    -> validation + report + existing HGS2 writer
    -> unchanged HARFANG renderer and GaussianSplat scene component
```

Keep the reducer independent of BGFX. The existing `gsplatc` frontend can expose it, and AssetC can pass an explicit metadata profile later. A C ABI wrapper is possible if another C application needs it; the initial implementation can use the established C++ data structures.

A **proposed, not currently implemented**, CLI could be:

```sh
gsplatc saari-probe.spz saari-1m.hgs \
  --reduce appearance --target-count 1048576 \
  --quality-profile saari.json --sh-degree 3 --normalize \
  --storage quantized --report saari-1m.report.json
```

Do not silently redefine today's `--max-count` behavior or apply midpoint reduction before the new reducer. Start from full input, make the algorithm explicit, and reject contradictory reduction settings. Reports should distinguish requested count, achieved count and whether the quality checks passed. A quality-constrained run must be allowed to stop above the requested count; a forced budget must not be labeled quality-preserving.

### Candidate generation and merging

1. Construct bounded local neighborhoods, initially kNN with approximately 8–16 candidates per splat. Avoid all-pairs comparisons. Rebuild/update neighborhoods progressively and make tie-breaking deterministic.
2. Reject obviously incompatible pairs before expensive scoring: inadequate support overlap, excessive separation relative to covariance, incompatible thin structures, large radiance differences or protected-region boundaries. Protect sky and island features separately; do not silently delete spatial outliers.
3. Rank remaining candidates using covariance/coverage distortion plus directional appearance error. A color-aware field-error method is a promising starting point, with an explicit SH3 penalty or sampled viewing directions. Position distance alone is insufficient, as the experiment demonstrates.
4. Merge position and covariance using weighted moments, then recover positive scales and a normalized quaternion. Average directional coefficients in a common SH basis. Covariance eigenvector rotation is not a reason to rotate SH: appearance coordinates and covariance orientation are separate contracts.
5. Choose an opacity rule compatible with the renderer and evaluate it against images. Matching Gaussian moments does not preserve ordered alpha compositing. Along a ray, transmittance is a product of terms `(1 - alpha_i(pixel))`; one replacement Gaussian generally cannot reproduce that product for every pixel and view.
6. Preserve original source count/provenance, antialiasing, SH layout, coordinate convention and fixed normalization. Recompute output bounds without changing the object's coordinate frame. Reject non-finite values, singular/invalid covariance and out-of-range opacity.

A native adaptation of the relevant MIT SplatTransform math is a useful candidate; select the production algorithm after comparative testing. Keep its notices and validate its behavior against the pinned source. A broader C++ merger designed from the published methods is also feasible. The GPL and noncommercial implementations should not be copied into HARFANG by default.

At Saari's size, the 304-byte canonical input is about 379 MiB. Input/output buffers, covariance caches and a neighborhood graph can bring the optimizer into the low single-digit GiB range. The external experiment's 1.37–1.44 GiB RSS demonstrates practical CPU feasibility, not the memory budget of a future implementation. Bound graph storage, reuse scratch, expose a thread count, and measure peak memory. Larger captures would justify chunking with overlap; they are outside this first asset's requirements.

### A renderer-based quality gate

A geometry-only cost is a search heuristic. Validate candidates with the current renderer before accepting them. This can be an additional C++ command-line evaluator using HARFANG/BGFX; it does not require changing the forward pipeline. CPU reduction and GPU evaluation should remain separate executable modes so conversion can still run without graphics initialization.

The first qualification set should include:

- The normal island navigation path, close details and silhouettes, the small figures, water/horizon transitions and sky coverage. Specify the supported navigation envelope; keep outside-envelope stress views separately labeled.
- Separate tuning and held-out camera sets, multiple resolutions, and enough intermediate frames to expose flicker. A few matching stills do not establish temporal fidelity.
- Full-image and region-specific PSNR/SSIM, error maps and coverage checks. Measure against both the full model and a round-trip control. Preserve exposure, background, FOV, antialiasing, SH degree and pixel-radius settings.
- Native visual review of details and motion, even when aggregate metrics pass. A large smooth sky can dominate averages and hide damage to a small feature.
- GPU timing on moving-camera routes, accounted memory, peak CPU memory, load time and file size. Measure with a fresh context and without another renderer competing for resources. Do not compare a cached static view to a moving baseline.
- Metal and D3D11 qualification for delivered assets. The optimizer itself can remain portable CPU C++.

As provisional investigation thresholds, consider at least 35 dB full-view PSNR and 0.98 SSIM over **every in-envelope validation view**, supplemented by region and motion review. These are proposed filters, not perceptual guarantees or results obtained in this study. Select thresholds jointly with the intended camera range; do not lower them merely to force a target count.

Keep SH degree and HGS quantization fixed while tuning count reduction. Once an acceptable reduced asset exists, measure SH reduction and delivery quantization as separate additional losses. Preserve a float32 intermediate for diagnosis; avoid repeated lossy conversion chains.

## Delivery plan and feasibility limits

| Stage | Concrete outcome | Planning estimate |
|---|---|---|
| Quality harness and algorithm comparison | Held-out Saari views, ROI metrics, reports, comparison against the measured baselines | 3–5 engineering days |
| CPU reduction prototype | Full import, covariance/appearance-aware merging, SH3/AA preservation, bounded memory, HGS2 output | 5–10 engineering days |
| Quality tuning and regression coverage | Synthetic edge cases, opacity/coverage policy, protected features, motion and backend checks | 5–10 engineering days |
| Toolchain integration | Stable CLI, explicit AssetC metadata, cache invalidation, dependency packaging, documentation | 3–5 engineering days |

These are planning estimates for an engineer familiar with HARFANG, roughly three to six weeks overall. They exclude training-system integration and do not guarantee a particular reduction ratio. A minimal experimental CLI is much quicker, as the external build demonstrates; the quality contract accounts for most of the engineering work.

Start with the 1,048,576 target because it offers a meaningful memory benefit with a smaller reduction request. Then compare 75%, 50% and 25% retained counts while keeping the same acceptance process. Only accepted outputs should become normal tutorial or Studio assets. If simple merging cannot meet the desired quality at the requested budget, retain more splats or add render-guided optimization; do not hide the loss behind a nominal count target.

No source/tutorial asset, rendering code or import default was changed for this study. The immediate conclusion is **go for a native offline optimizer prototype and quality harness; no-go for treating naive sampling or the tested distance-only merger as a finished visual-preservation solution**.
