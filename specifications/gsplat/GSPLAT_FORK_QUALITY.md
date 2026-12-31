# GaussSimplify fork: appearance and projected coverage

Date: 2026-12-07. Native CPU reduction, validated on macOS ARM64 with HARFANG/Metal.

## Result

The [Astrofra fork](https://github.com/astrofra/GaussSimplify/tree/harfang-quality), revision `ba1d478439ba9d50cb910310373a0c34f3224889`, produces substantially better Saari reductions than upstream `ef09e73907df959767902fd2d2b7a2e5a49c59a8`. At 50,000 splats, mean PSNR rises from **19.17 to 27.41 dB** and mean SSIM from **0.7661 to 0.8568** across twelve fixed views. At **25,000 splats**, the fork still beats upstream 50,000 on PSNR in every tested view. This is a useful reduction in primitive count for a given approximate quality, not lossless decimation.

The source contains **1,307,339** splats. The current 50,000 target retains only **3.82%**. Fine silhouettes and texture remain visibly degraded at this budget even with the improvements. The attached Studio screenshots alone cannot distinguish reduction loss from source defects or rendering settings; the measurements below use the original SPZ as their reference under identical rendering conditions.

## Implementation

The quality changes live in the standalone fork; HARFANG invokes it with `--metric appearance --opacity-mode coverage --prune-threshold 0`. Its CLI/API defaults remain `distance` and `legacy`, but the greedy-selection correction applies to both modes.

1. **Fix edge ordering.** Upstream partially sorts only a prefix, then may walk an unsorted tail after encountering conflicting edges. Sort all finite candidates and break ties by edge index before choosing disjoint pairs. This prevents selecting costly merges ahead of cheaper available pairs.
2. **Rank by appearance and geometry.** Use regularized Bhattacharyya distance for center/covariance differences, squared opacity difference, and spherical-mean RGB coefficient error over every retained SH band. Weight importance by squared alpha and RMS projected ellipse area. This favors compatible merges and avoids treating thin visible surfaces as negligible because their volume is small. Spatial kNN still defines candidate pairs.
3. **Fit projected coverage.** For each merged pair, compare the replacement with `a*gA + b*gB - a*b*gA*gB`, the pair's combined alpha. Analytic Gaussian product integrals evaluate seven orthographic projections. Solve opacity for six uniform scale candidates and retain the least-squares fit. This reduces holes and excessive changes in footprint compared with always using probabilistic-OR peak opacity.
4. **Fix kNN buffers.** Replace the fixed 64-element query buffers with per-thread buffers sized to k, and exclude the query by index. This handles k above 63 and coincident centers safely.

Upstream weighted position/covariance moment matching and SH averaging remain. The SH basis does not rotate when covariance eigenvectors change. The new ranking and coverage fitting use relative regularization and double precision internally. The inherited merge covariance floor and mass weighting still impose limits. See the fork's [QUALITY.md](https://github.com/astrofra/GaussSimplify/blob/ba1d478439ba9d50cb910310373a0c34f3224889/QUALITY.md) for formulas and assumptions.

## Measurement protocol

- Input: `tutorials/resources/gaussian_splatting/source/saari-probe.spz`, SHA-256 `34b352905666508d92d19f5d97b7168588985177bb7992792c0d89f22bc77739`; SPZ3, SH3, antialiasing enabled.
- Both reducers: spatial k=16, opacity pruning disabled, SH3 retained. Output PLY is converted to float32 HGS2; the source antialiasing flag is restored because GaussForge's PLY writer omits it.
- Render: 1280×720 RGBA8, Metal, fixed source normalization and -90° X rotation, 60° perspective FOV, near/far 0.01/100, native splats, 256-pixel radius cap. Constant dark background; no scene light, fog or tone mapping.
- Twelve fixed trackball poses include near/far and oblique views. **All were used during development; this is not a blind test, a temporal test, or a representative scene suite.** The exact poses and transform are in `harfang/tests/gaussian_reduction_probe.lua` and the measurement JSON.
- RGB8 PSNR and Gaussian-window SSIM are measured against renders of the original SPZ. Reported means average per-view scores. Also record worst-view PSNR and a fixed central detail window (not a semantic foreground mask). Global scores can hide small silhouette errors.
- An unreduced SPZ→PLY→HGS round-trip control scores 98.04 dB mean PSNR and approximately 1.0 SSIM, isolating reduction loss from this format conversion.

Full per-view records: [GSPLAT_FORK_QUALITY_MEASUREMENTS.json](GSPLAT_FORK_QUALITY_MEASUREMENTS.json).

| Count | Upstream mean PSNR | Fork mean PSNR | Fork worst PSNR | Upstream mean SSIM | Fork mean SSIM |
|---:|---:|---:|---:|---:|---:|
| 1,048,576 | 33.22 dB | 49.82 dB | 43.05 dB | 0.9517 | 0.9947 |
| 653,670 | 29.74 dB | 38.21 dB | 30.79 dB | 0.9090 | 0.9627 |
| 250,000 | not measured | 33.75 dB | 27.22 dB | not measured | 0.9221 |
| 50,000 | 19.17 dB | 27.41 dB | 23.85 dB | 0.7661 | 0.8568 |
| 25,000 | not measured | 24.55 dB | 20.19 dB | not measured | 0.8323 |

The fork at 653,670 exceeds upstream 1,048,576 on mean PSNR/SSIM, and on PSNR in 11/12 views; one view is 1.09 dB worse. At 250,000 its mean PSNR is similar to upstream 1,048,576, but SSIM and worst-view PSNR are lower: **do not call these outputs equivalent**. At 25,000 it exceeds upstream 50,000 by at least 1.34 dB in each view, although both lose substantial detail versus the original.

### Why coverage fitting matters

The greedy-order fix alone raises mean PSNR at 1,048,576 from 33.22 to 41.81 dB, but lowers the 50,000 result to 15.70 dB. Adding appearance ranking without coverage fitting gives 17.19 dB at 50,000. Coverage fitting with distance ranking reaches 25.89 dB; the combined appearance/coverage mode reaches 27.41 dB. Correct ordering is necessary, but it does not make the inherited opacity rule suitable for aggressive reduction.

The full CLI takes about 5–8 seconds with eight OpenMP threads on the tested machine, including SPZ reading and PLY writing. Peak RSS is about 1.3–1.7 GiB. These are single runs, not stable timing benchmarks. Fewer primitives do not guarantee a proportional GPU speedup: larger fitted footprints can increase overdraw.

## Integration and reproduction

There is no `extern/GaussSimplify` submodule: `tools/gauss_simplify` builds the external executable through CMake ExternalProject and downloads sources into the build tree. The dependency now points to Astrofra's fork at an immutable revision. A persistent local checkout can be selected with `-DHG_GAUSS_SIMPLIFY_SOURCE_DIR=/absolute/path/to/GaussSimplify`. See the [tool README](../tools/gauss_simplify/README.md).

AssetC's existing binary-hash cache automatically invalidates externally reduced assets after a toolchain update. Metadata and Studio controls are unchanged. No source asset or user reduction setting is rewritten. Source count, AA, SH degree, original normalization bounds and import transforms retain their cooking contract.

From the workspace root, with the original upstream CLI and the new fork CLI built separately:

```sh
python3 harfang3d/harfang/tests/run_gaussian_reduction_probe.py \
  --source harfang3d/tutorials/resources/gaussian_splatting/source/saari-probe.spz \
  --baseline build/gsplat-optimization-study/gauss-build/gauss_simplify \
  --candidate build/gauss-quality/gauss_simplify \
  --gsplatc build/lua-cmake/tools/gsplatc/gsplatc \
  --lua build/lua-cmake/extern/lua/lua \
  --module build/lua-cmake/languages/hg_lua \
  --assets build/lua-cmake/gaussian_splatting/Release/app/resources_compiled \
  --output build/saari-quality-reproduction \
  --targets 1m:1048576,half:653670,250k:250000,50k:50000,25k:25000
```

The harness requires NumPy, SciPy, Pillow and a usable Metal renderer. It checks the source hash, captures the reference/control/variants and writes `quality-metrics.json`. The full five-target matrix additionally evaluates upstream at 250,000 and 25,000; those two upstream budgets are absent from this report's initial measurements. A focused reproduction can use `--targets 50k:50000`.

## Validation and next steps

All 43 fork native tests pass, covering the selector, DC/SH3/covariance/opacity ranking, large kNN queries and coverage fitting against numerical alpha images. Saari at 50,000 produces a byte-identical PLY with one and eight OpenMP threads on the tested machine.

The signed Studio package contains the pinned fork's 0.2.0 executable. Its installed tools pass all 17 AssetC integration tests and five cooking tests, including GPU equivalence of baked and node transforms. The test harness copies sibling runtime libraries when relocating installed tools. Running the new reproduction harness with the packaged reducer/converter at 50,000 yields exactly the same per-view scores as the initial measurement.

Installed AssetC cooks an isolated copy of Saari and its current metadata to **50,000 of 1,307,339 splats**, quantized HGS2, SH3, with AA preserved, source normalization and -90° X rotation. Output: **2,673,615 bytes**, **11.09 s** wall time for this single complete cook. A second run preserves the cached output. This quantized cooking check is functional; the image-quality table uses float32 to isolate reduction error. Documentation regeneration reports zero unresolved links and zero missing images.

The pairwise fit ignores surrounding occluders, perspective, antialias filtering, renderer clamps and ordered directional RGB compositing. A hard target still forces harmful merges. Windows/D3D11, Linux and WASM have not been qualified for these changes.

Next priorities are independent camera routes and additional captures, silhouette/coverage/temporal checks, a quality stop rule that can refuse a damaging count, and render-guided fitting of merged position/covariance/SH. Training-free CPU fitting remains the first option; fitting against reference images is a separate, more expensive step if stronger reductions must preserve fine detail.
