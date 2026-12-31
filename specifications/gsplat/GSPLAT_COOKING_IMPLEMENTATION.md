# Gaussian reduction and baked import transforms

Status: implemented on `gsplat-editor`, validated on macOS ARM64 / Metal, 2026-12-07.

## Integration

AssetC delegates import to `gsplatc`. When explicitly selected, `gsplatc` invokes GaussSimplify as a separate executable in the AssetC host toolchain. The build integration lives in `tools/gauss_simplify`; no GaussSimplify library is linked into HARFANG, Studio, AssetC or `gsplatc`. Runtime rendering and scene components continue to consume ordinary HGS2 assets.

The Astrofra GaussSimplify fork v0.2.0 is pinned to `ba1d478439ba9d50cb910310373a0c34f3224889`, GaussForge v0.5.5 to `2ad4a38557dd47d130fd8717971e230a18ff9a72`. An isolated ExternalProject keeps their dependencies separate from the engine's dependencies. The fork owns portable build defaults; HARFANG no longer patches reducer sources. CMake 3.26+, C++17 and OpenMP are required; first build downloads the sources. `HG_BUILD_GAUSS_SIMPLIFY=OFF` retains the ordinary converter. `HG_GAUSS_SIMPLIFY_SOURCE_DIR` optionally selects a persistent local fork checkout for development.

The original v0.1.3 integration's Release executable was 908,608 bytes and its OpenMP runtime 737,680 bytes, approximately 1.57 MiB together. Sizes change with the fork revision. The macOS package uses a relative loader path and includes dependency license notices. The full Studio macOS packager checks that both files are installed and that the installed reducer can execute. Windows and Linux remain unvalidated.

## Metadata and Studio

See the [Asset Compiler manual](../doc/doc/man.AssetCompiler.md) for the complete schema and CLI example. The additional fields are:

| Field | Default | Contract |
| --- | --- | --- |
| `splat-axes` | `rdf` | Binary SPLAT only. Select `rub` for sources already in right/up/back coordinates |
| `reduction` | `uniform` | Legacy midpoint selection, or explicit `gauss-simplify` merging |
| `pre-translate` | `[0,0,0]` | Finite XYZ translation in output units |
| `pre-rotate` | `[0,0,0]` | Finite XYZ Euler angles in degrees, HARFANG default YXZ order |
| `pre-scale` | `1` | Finite, positive uniform scalar; no reflections or XYZ scale |

GaussSimplify runs for a positive `max-count`. Zero or omission keeps every source splat, skips external reduction and does not require the reducer executable. Normalization and baked transforms still apply. Each setting inherits individually from the default profile. Studio exposes the same settings for source PLY, SPLAT and SPZ files and edits the default profile, preserving other profiles. The inspector's `0 = all` removes `max-count` while preserving the selected reduction method. Explicit zero is also accepted in metadata and on the `gsplatc` command line, and can override an inherited profile budget. Compiled HGS assets remain read-only in this source import inspector.

## Cooking contract

1. Import and validate source attributes with the selected maximum SH degree. Resolve the [source axes](SPECS_GAUSSIAN_SPLATTING_HGS2.md#binary-splat-coordinates) before computing bounds. Gaussian PLY and binary SPLAT default to RDF. SPZ retains the stored axes.
2. For external reduction, exchange the complete input as float32 Graphdeco PLY in RDF coordinates in a separate temporary directory per job. Convert the result back to the native frame. Disable opacity threshold pruning. Select `--metric appearance --opacity-mode coverage` to rank by covariance/opacity/SH and fit projected alpha coverage. See the [fork quality report](GSPLAT_FORK_QUALITY.md).
3. Restore source count and antialiasing metadata omitted by the external PLY writer.
4. Optionally normalize using the **complete original source** position bounds.
5. Bake uniform scale, then rotation, then translation.
6. Recompute centre bounds, validate the result, and write HGS2 with the selected storage mode. Node transforms apply to this cooked asset at runtime.

For the similarity transform `p' = s R p + t`, covariance becomes `Σ' = s² R Σ Rᵀ`. Axis scales are multiplied by `s`, and `R` is composed with the stored Gaussian quaternion. SH coefficients are rotated within each band so `f_new(d) = f_old(Rᵀ d)`; DC is unchanged. The real SH basis matches the native projection shader. A 4-latitude × 8-azimuth spherical quadrature integrates all products through degree six, giving the SH0–3 rotation to floating-point precision. There is no directional warp approximation with uniform scale.

Source files are never rewritten. After recompiling a Y-down SPLAT, remove any 180° X correction previously applied in pre-rotation, node transforms or scripts. A redundant reduction target skips merging.

Unknown/invalid fields, a missing reducer, nonzero subprocess status or invalid output fail the cook. There is no fallback to another reduction method. External output is validated for count and SH degree before serialization. Temporary files are removed on normal success or failure; forced process termination can leave temporary files. Conversion errors leave an existing direct CLI output untouched. AssetC removes stale outputs when scheduling a rebuild and retries failed jobs. Both executable hashes and all effective cooking fields participate in its cache. POSIX subprocess arguments preserve literal spaces, quotes, dollars and backticks.

## Binary SPLAT migration checks

On macOS ARM64 with Metal, the Houseplant scene rendered upright with zero rotation. Compared with the previous import and a 180° node rotation, the maximum absolute difference per RGB8 channel was 1 in Forward and 3 in AAA for all 113,648 splats. With GaussSimplify reducing the capture to 10,000 splats, the maxima were 2 and 1 respectively. The camera and scene were unchanged apart from the node rotation.

An existing AssetC cache rebuilt the plant once and reused it on the next run. Selecting `rub` on the same input reproduced the old HGS2 bytes. The cooking test also compares equivalent RDF and RUB sources through reduction, normalization and a nontrivial baked transform.

## Original validation on 2026-12-07

All of the following passed with real executables:

- 11 existing native converter groups: input validation, formats and HGS2 storage.
- 17 AssetC integration tests: conversion, profile inheritance, invalid metadata, daemon changes, cache reuse/invalidation, missing/failing/repaired reducer, and literal paths. Reducer changes only invalidate external-reduction jobs.
- 5 cooking tests: identity, translation/scale, overflow and destination preservation, source-bound normalization, SPZ SH3/AA/provenance, covariance rotation and independent directional checks of each SH band.
- The cooking GPU test compares baked transforms with the equivalent scene-node transform at three camera positions. Maximum RGB8 difference on Metal: **0**.
- A packaged Studio project loads two shared, reduced plant instances with `[180,0,0]` baked pre-rotation and identity node rotations. The viewport shows upright pots, and the source inspector loads the cooking fields correctly. Clicking Apply in the installed app round-trips those fields and preserves an alternate profile.
- macOS app installation, standalone reducer execution and deep code-signature verification pass. The Lua tutorial package includes the external tool.

Reproduce the focused automated tests from the workspace root:

```sh
python3 harfang3d/tools/assetc/tests/test_gsplat.py \
  --assetc build/lua-cmake/tools/assetc/assetc \
  --gsplatc build/lua-cmake/tools/gsplatc/gsplatc \
  --gauss-simplify build/lua-cmake/tools/gauss_simplify/build/bin/gauss_simplify \
  --output build/gsplat-cooking-tests/assetc

python3 harfang3d/tools/gsplatc/test_cook.py \
  --gsplatc build/lua-cmake/tools/gsplatc/gsplatc \
  --gauss-simplify build/lua-cmake/tools/gauss_simplify/build/bin/gauss_simplify \
  --output build/gsplat-cooking-tests/cook \
  --lua build/lua-cmake/extern/lua/lua \
  --module build/lua-cmake/languages/hg_lua \
  --assets build/lua-cmake/gaussian_splatting/Release/app/resources_compiled
```

GPU arguments are optional for headless builders. `--renderer dx11` selects the corresponding GPU test backend on Windows; that run has not been performed.

## Initial Saari end-to-end check (upstream v0.1.3)

The tutorial's `saari-probe.spz` was copied into an isolated test source directory and cooked by the **installed** AssetC/gsplatc/GaussSimplify toolchain:

| Metric | Result |
| --- | --- |
| Source / retained count | 1,307,339 / 653,670 |
| Stored SH degree / source AA | 3 / preserved |
| HGS2 storage | Quantized |
| Output bytes | 27,201,431 (25.94 MiB) |
| Total wall time, single run | 8.88 s |
| Runtime check | Six 1280×720 Metal views rendered successfully |

This historical check confirms the toolchain works; it is **not** a visual-quality acceptance result. Upstream GaussSimplify merges covariance, opacity and SH but chooses pairs by spatial proximity. The current fork changes this selection and the opacity fit; new measurements are recorded in [GSPLAT_FORK_QUALITY.md](GSPLAT_FORK_QUALITY.md). The original tutorial assets and their reduction settings remain unchanged by these tests.

The external mode currently imports the full source within HARFANG's existing count/expanded-size limits. Smaller output targets do not bypass input limits. Parallel AssetC jobs can have substantial combined memory use; large batches should limit the number of simultaneous cooks. Quality-constrained merging, automated view-dependent acceptance and nonuniform baked scale are future work.
