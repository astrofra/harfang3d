# Roadmap for an OpenPBR Surface shader in HARFANG

Started on 2026-12-28 for HARFANG 3.5.0, with a [legacy PBR baseline](#visual-baseline-for-the-existing-pbr-shader) reviewed at `590f2f5`. The [first opaque implementation](#mixed-scene-integration) runs in both paths on Metal. A [Blender comparison](#blender-reference) covers the tutorial grid under direct light. The [HDR probe calibration](#hdr-probe-calibration) measures scene-linear reflections at five bake sizes. Full qualification, USD import checks and performance measurements remain open.

**[Compare the tutorial spheres](#tutorial-sphere-grid)** · [PBR vs OpenPBR](OPENPBR_SPHERE_GRID.html) · [HARFANG vs Cycles](OPENPBR_SPHERE_GRID.html#cycles) · [GGX multiple scattering](OPENPBR_SPHERE_GRID.html#energy) · [Probe calibration](OPENPBR_SPHERE_GRID.html#ibl) · [Probe sizes](OPENPBR_SPHERE_GRID.html#resolution) · [Lua tutorial](../tutorials/scene_openpbr.lua)

**2026-12-29** · [Compensating for multiple reflections between microfacets](#ggx-multiple-scattering) raised the roughest metal from 49.5% to 88.0% of the Cycles mean luminance under the street HDR. The [textured grid](OPENPBR_SPHERE_GRID.html#energy-grid) and [white furnace](OPENPBR_SPHERE_GRID.html#furnace) show the change in both render paths.

## Recommendation

Use [`core/shader/openpbr.hps`](../core-package/core/shader/openpbr.hps) as an opt-in ubershader. [`pbr.hps`](../core-package/core/shader/pbr.hps) remains the default for existing scenes, importers and new projects. A material selects its program explicitly, with no global renderer switch or automatic migration.

Target [OpenPBR Surface 1.1.2](https://github.com/AcademySoftwareFoundation/OpenPBR/releases/tag/v1.1.2) in **both classic forward and forward AAA**. Start with opaque dielectrics, metals and emission. The existing passes already supply the lights, shadow maps, probes and surface attributes needed for this first implementation. Prove it with a mixed scene before considering any change to the pipeline. Coat, fuzz and anisotropy will test how far the current interfaces can go. Refraction through other objects and spatial subsurface scattering are the most likely reasons to revisit them.

Use **two complementary scenes**. Import the [ASWF OpenPBR Shader Playground](https://dpel.aswf.io/openpbr-shader-playground/) through [HARFANG's USD importer](https://github.com/harfang3d/usd-importer) for production comparisons. Use the same tutorial grid in Blender and HARFANG for automated measurements independent of USD conversion.

## Tutorial sphere grid

The [OpenPBR scene](../tutorials/resources/materials/materials_openpbr.scn) duplicates the [original PBR tutorial](../tutorials/resources/materials/materials.scn). Both use the same twelve spheres, backing plane, 28 texture bindings, camera, shadow-casting spotlight and environment probe. Only the shader and its material parameters change. The original scene stays available for comparison.

**Start with the concrete and wood in the bottom row.** The lit areas are darker in OpenPBR. The scratched metal at the upper left has a broader highlight after [probe calibration](#hdr-probe-calibration). Open the [comparison page](OPENPBR_SPHERE_GRID.html) locally in a browser and drag the divider across any sphere, or select a shader to see the whole frame. The menu also offers Cycles and EEVEE comparisons. The page reads the PNGs in `img/` and works offline.

| PBR · Forward | OpenPBR · Forward |
| --- | --- |
| [![Original twelve spheres in classic forward](img/grid-pbr-forward.png)](img/grid-pbr-forward.png) | [![Same twelve spheres using OpenPBR in classic forward](img/grid-openpbr-forward.png)](img/grid-openpbr-forward.png) |
| **PBR · Forward AAA** | **OpenPBR · Forward AAA** |
| [![PBR grid in AAA, with a red reflection on the rusted metal](img/grid-pbr-aaa.png)](img/grid-pbr-aaa.png) | [![OpenPBR grid in AAA with the same reflection and darker diffuse materials](img/grid-openpbr-aaa.png)](img/grid-openpbr-aaa.png) |

### Concrete and wood at the same exposure

| PBR · Forward detail | OpenPBR · Forward detail |
| --- | --- |
| [![Bright concrete and wood on the bottom row](img/grid-pbr-forward-detail.png)](img/grid-pbr-forward-detail.png) | [![OpenPBR concrete and wood at the same pixel coordinates](img/grid-openpbr-forward-detail.png)](img/grid-openpbr-forward-detail.png) |

These are 520 × 260 crops starting at pixel (340, 580). The table gives median 8-bit RGB in a 64 × 64 square centered at each listed coordinate. Coordinates start at the upper left of the full image.

| Material and center | PBR forward | OpenPBR forward | PBR AAA | OpenPBR AAA |
| --- | --- | --- | --- | --- |
| Concrete (470, 710) | 188, 171, 150 | 146, 135, 124 | 186, 170, 149 | 144, 133, 122 |
| Wood (730, 710) | 197, 138, 89 | 154, 110, 73 | 195, 137, 88 | 152, 108, 72 |
| Scratched metal (210, 190) | 85, 81, 77 | 99, 96, 95 | 85, 81, 77 | 99, 96, 96 |

The spot + HDR captures and tables use the scenes at `b487b3e`, with a black specular color on the spotlight. Both tutorial scenes now use white specular, so fresh captures include the spot highlight. The direct-light and HDR-only checks set their own lighting.

The direct diffuse normalization of `1/π` in OpenPBR matters most on the dielectrics. Indirect lighting, occlusion and normal mapping also differ. In AAA the red sphere reflects in the rusted metal directly above it in both shaders. The mirror sphere in the middle row uses alpha blending at opacity 0.468 in both scenes. This checks partial coverage without modelling glass transmission.

### Run the comparison

Use the Lua module and asset compiler from the same revision. From [`tutorials/`](../tutorials), compile the resources and start the viewer.

```sh
assetc resources resources_compiled -api MTL -platform osx
lua scene_openpbr.lua
```

Press **Space** to alternate between OpenPBR and PBR, **A** to switch between Forward and AAA, and **Esc** to exit. To capture all six PNGs with the current lighting, run `lua scene_openpbr.lua resources_compiled /tmp/hg-sphere-grid`. Each AAA run starts with fresh history.

The captures use Metal on an Apple M3 Pro with the HARFANG 3.5.0 runtime at `f844db0` and the calibrated shader in this revision. Both paths render frame 127 at 1200 × 900 in RGBA8 with D24, fixed scene time and no MSAA. AAA uses the [linear display curve](SPECS_FORWARD_AAA_COLOR_CALIBRATION.md), exposure 1, gamma 2.2, half-resolution SSGI and SSR, two samples and TAA weight 0.1. Bloom, motion blur and sharpening are off. Both shaders were recaptured with these settings. The historical AAA baseline below used Reinhard. All four full frames repeated byte for byte in separate processes.

The conversion preserves base RGB and alpha. ORM green sets specular roughness, blue sets metalness and red scales indirect light. Nine spheres use base, normal and ORM textures. The orange sphere uses a base texture alone. Emission stays off. The remaining OpenPBR inputs use the [shader defaults](../core-package/core/shader/openpbr.hps).

The first render exposed a vertical seam on the rock. Parts of [the original sphere](../tutorials/resources/materials/sphere.geo) store nearly parallel tangents and bitangents. [OpenPBR](../core-package/core/shader/openpbr_fs.sc) now derives the frame orientation from UV and position gradients in both color and AAA attribute passes. Before probe calibration, between columns 461 and 462 over rows 115–245, the mean absolute red-channel step fell from 9.83 to 1.67 codes in Forward and from 6.31 to 1.37 in AAA. The mesh and both PBR captures remained unchanged.

## Blender reference

**Use Cycles as an independent reference for the direct-light test.** Use EEVEE as a second real-time comparison. Both rendered this fixture with Blender 5.4.0 Alpha, build [`322b32c6356a`](https://github.com/blender/blender/blob/322b32c6356a/source/blender/nodes/shader/nodes/node_shader_bsdf_open_pbr.cc) for macOS arm64. The [Blender developers](https://forum.blender.org/t/openpbr-feedback-discussion/45831) describe differences in lobe support between engines. This preliminary comparison covers only the materials below. The [ASWF specification and MaterialX implementation](https://github.com/AcademySoftwareFoundation/OpenPBR/tree/v1.1.2) remain the basis for qualification.

The [Blender script](../harfang/tests/openpbr_grid_blender.py) reads the OpenPBR tutorial scene, both original `.geo` meshes, split normals, UVs and 28 texture bindings. It builds 13 native `ShaderNodeBsdfOpenPBR` materials and packs the textures into the generated `.blend`. It stops if the dedicated node is missing, as on Blender 4.0.2. The camera matches the 1200 × 900 framing with a 30° vertical field of view. UV V and tangent-space green both flip. Base maps use sRGB, normal and ORM maps use non-color data. Green drives roughness and blue drives metalness. Cycles traces occlusion, so the red channel stays out of the base color.

### Tutorial lighting

| HARFANG OpenPBR · AAA | Cycles · OpenPBR |
| --- | --- |
| [![AAA with the original spotlight and prefiltered probe](img/grid-openpbr-aaa.png)](img/grid-openpbr-aaa.png) | [![Cycles with the original HDR environment and reflections of the neighbouring spheres in the mirror](img/grid-cycles-tutorial.png)](img/grid-cycles-tutorial.png) |

In the [spotlight comparison](OPENPBR_SPHERE_GRID.html#cycles), move the divider over the mirror. Cycles reflects the neighbouring spheres and the street in the HDR image. The transparent HARFANG draw uses the probe. Look next at the reflection of the red sphere in the rusted metal above it.

Use this pair for visual review. HARFANG uses a zero-radius spot with no distance attenuation and a black specular term. The Blender spot keeps its position, cone, color and diffuse-only intent. Its power is scaled at the grid origin using `4π × distance² × peak diffuse intensity`. The inverse-square falloff elsewhere, cone interpolation, shadowing and light transport differ. Cycles samples the source HDR environment at strength 1 with four bounces, 128 samples per pixel and denoising. HARFANG uses filtered cubemaps and, in AAA, screen-space contributions.

### Matched direct light

| [HARFANG Forward](OPENPBR_SPHERE_GRID.html#direct) | HARFANG AAA | Cycles | [EEVEE](OPENPBR_SPHERE_GRID.html#eevee) |
| --- | --- | --- | --- |
| [![OpenPBR in Forward with one white directional light](img/grid-openpbr-direct-forward.png)](img/grid-openpbr-direct-forward.png) | [![AAA under the same directional light](img/grid-openpbr-direct-aaa.png)](img/grid-openpbr-direct-aaa.png) | [![Cycles with zero indirect bounces and no denoising](img/grid-cycles-direct.png)](img/grid-cycles-direct.png) | [![EEVEE with one white sun](img/grid-eevee-direct.png)](img/grid-eevee-direct.png) |

One white directional light shines along the camera axis with equal unit diffuse and specular intensity. Shadows and ambient light are off. Blender uses a zero-angle sun and a black world. Cycles uses zero indirect bounces, 128 CPU samples per pixel, seed 0, no adaptive sampling and no denoising. EEVEE uses 64 samples. The generated HARFANG scene sets `uOpenPBRBase.w` to zero, suppressing the entire indirect term including SSR. It reuses the [Lua capture settings](#run-the-comparison) and the original source assets.

The [measurement script](../harfang/tests/openpbr_grid_compare.py) takes a 64 × 64 square at every combination of x = 210, 470, 730, 990 and y = 190, 450, 710. Each entry is the mean absolute difference from Cycles over all pixels and RGB channels, in 8-bit display codes. The opaque average covers 45,056 pixels. The mirror is scored separately.

| Region | Forward | AAA | EEVEE | Cycles repeat, 64 samples, seed 19 |
| --- | ---: | ---: | ---: | ---: |
| **Eleven opaque patches** | **2.206** | **2.300** | **0.736** | **0.102** |
| Concrete | 1.299 | 1.431 | 0.120 | 0.062 |
| Wood | 1.035 | 0.971 | 0.252 | 0.050 |
| Scratched metal | 2.439 | 2.765 | 1.054 | 0.111 |
| Metal plates | 7.037 | 6.955 | 3.277 | 0.383 |
| Partially opaque mirror | 17.209 | 2.883 | 1.947 | 0.860 |

The metal plates show the largest opaque discrepancy. Check the narrow highlight, tangent basis, texture filtering and compression separately before changing the BRDF. As a negative control, removing all nine ORM maps from HARFANG raised the opaque errors to 9.764 and 9.758 in Forward and AAA respectively.

**The mirror isolates a compositing difference.** The original mesh culls the back face. Blender sets its back-face opacity to zero so a ray encounters one visible layer at opacity 0.468. Median RGB at the central patch is (56, 66, 80) in Cycles, EEVEE and AAA, and (42, 49, 59) in classic Forward. Removing the mirror gives (74, 87, 106) in both HARFANG paths in a 24 × 24 patch centered at (731, 489), away from the highlight. At that location the covered background measures (41, 47, 57) in classic and (56, 66, 80) in AAA. These results follow the [legacy gamma and linear blending rules](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md#implementation-check). At negligible reflected radiance the predicted background multipliers are `0.532` and `0.532^(1/2.2)` respectively.

**Limits of the evidence.** The Blender renders use scene-linear Rec.709, exposure 0 EV, Raw view and gamma 2.2. The script saves 32-bit float EXRs and display PNGs. The direct Cycles EXR peaks at 22.59 in one channel, while PNG clips at 1. These scores describe the displayed patches only. Acceptance still requires pre-display HARFANG floating-point captures, convergence checks on highlights and grazing angles, and comparison with the pinned OpenPBR model.

### Reproduce the Blender checks

From the repository root, use a [Blender build](https://builder.blender.org/download/daily/) containing the native node. The first command needs only NumPy, Pillow and the checked-in captures. The remaining commands generate packed scenes, EXRs and PNGs outside the checkout. The capture step uses the matching HARFANG Lua module and asset compiler on the search path and a compiled `tutorials/resources_compiled` for Metal.

```sh
python3 harfang/tests/openpbr_grid_compare.py
out=$(mktemp -d)
render_grid() {
    blender -b --factory-startup --disable-autoexec --python-exit-code 1 \
        -P harfang/tests/openpbr_grid_blender.py -- "$@"
}
render_grid "$out" --samples 128
render_grid "$out" --direct --samples 128
render_grid "$out" --direct --engine eevee --samples 64
render_grid "$out/repeat" --direct --samples 64 --seed 19
python3 harfang/tests/openpbr_grid_compare.py "$out" --capture --repeat "$out/repeat/grid-cycles-direct.png"
```

The capture step compiles temporary scene overrides for the direct light, missing mirror and missing ORM maps. It mounts each override ahead of the compiled tutorial assets and leaves both tutorial scenes intact.

## HDR probe calibration

**Start with the scratched metal at the upper left.** Drag across the highlight to isolate the [lookup and filtering changes](OPENPBR_SPHERE_GRID.html#ibl), then the [multiple scattering correction](OPENPBR_SPHERE_GRID.html#energy-grid). Compare the final result [against Cycles](OPENPBR_SPHERE_GRID.html#cycles). Both HARFANG paths use [`openpbr.hps`](../core-package/core/shader/openpbr.hps). The tighter direct-light comparison still reproduces all six original HARFANG images byte for byte, including the two negative controls in each path.

Two effects were visible in the same reflection.

- **Intensity.** The blue channel in [`brdf.dds`](../core-package/core/pbr/brdf.dds) records roughness decreasing from 0.998 to 0.002 down the rows. Sampling `1 − roughness` restores the correct endpoints. At normal incidence the mirror now takes a scale of 1 instead of 0.309. Its mean luminance on the HDR chart went from 35.0% to 100.3% of the Cycles value. Custom BRDF tables must follow this row order.
- **Spread.** The [fragment shader](../core-package/core/shader/openpbr_fs.sc) now maps perceptual roughness to the prefiltered radiance mip separately from the BRDF. On a 256 px face, roughness 0, 0.3, 0.8 and 1 select levels 0, 5.27, 7.24 and 7.69. The previous rule selected 0, 3, 8 and 8 after clamping. The last 1 × 1 level is constant across all faces. Blending it with the previous level preserves some directionality. Direct lighting, AAA attributes, SSR, exposure and gamma are unchanged. No fuzz or coat was added.

### Textured grid under the original spot and HDR

The [measurement script](../harfang/tests/openpbr_grid_compare.py) reports mean absolute RGB differences in 8-bit codes inside disks of radius 96 px around the twelve centers used above. The aggregate excludes the blended mirror. These images provide a visual cross-check under approximate lighting. The fit uses a separate linear HDR scene.

| Region | [Forward original](img/grid-openpbr-before-forward.png) | [Single](img/grid-openpbr-single-forward.png) | [Compensated](img/grid-openpbr-forward.png) | [AAA original](img/grid-openpbr-before-aaa.png) | [Single](img/grid-openpbr-single-aaa.png) | [Compensated](img/grid-openpbr-aaa.png) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Scratched metal | 19.112 | 8.755 | 8.254 | 18.623 | 8.468 | 7.008 |
| Rusted metal | 12.435 | 8.813 | 7.579 | 10.902 | 8.731 | 6.459 |
| Painted wood, blue | 4.886 | 3.735 | 3.670 | 5.316 | 4.735 | 4.639 |
| Wood | 6.063 | 3.578 | 3.645 | 4.166 | 2.556 | 2.485 |
| Brick | 18.932 | 20.269 | 20.191 | 19.493 | 20.821 | 20.720 |
| **Eleven opaque spheres** | **10.574** | **6.918** | **6.752** | **9.998** | **6.745** | **6.330** |

Original refers to `7bea25b`. With only the table correction at `f11a828`, the aggregate reached 8.587 in Forward and 8.593 in AAA. Single includes the calibrated mip curve at `a8910de`. The last step adds indirect GGX multiple scattering. The largest gains are on the rusted and scratched metals. Wood regresses slightly in Forward and the brick still scores worse than the original in both paths. Check its diffuse lighting and occlusion separately. The mirror and tinted reflections also depend on which objects are visible to SSR.

### Isolating roughness

| [Forward · single scatter](OPENPBR_SPHERE_GRID.html#energy) | [Forward · compensated](OPENPBR_SPHERE_GRID.html#probe) | Cycles |
| --- | --- | --- |
| [![Calibrated single scattering leaves the roughest metals dark](img/grid-ibl-single.png)](img/grid-ibl-single.png) | [![Multiple scattering brightens the bottom row while preserving the mirror](img/grid-ibl-forward.png)](img/grid-ibl-forward.png) | [![The same metal grid with path-traced reflections](img/grid-ibl-cycles.png)](img/grid-ibl-cycles.png) |

Read left to right. The rows use roughness values `0, .05, .1, .15`, then `.2, .25, .3, .4`, then `.5, .6, .8, 1`. All spheres are neutral metals with linear base color 0.6. There are no material textures, direct lights, floor, ambient term or screen-space reflections. Cycles sees the original HDR at strength 1 with the other spheres hidden from secondary rays. The [Blender generator](../harfang/tests/openpbr_ibl_blender.py) uses the native OpenPBR node, one bounce, 256 samples per pixel and no denoising. The images use gamma 2.2 for display.

The [Lua test](../harfang/tests/openpbr_ibl.lua) renders the production Forward shader to RGBA32F. It inverts the display power before measuring luminance, preserving values over 1. Cycles supplies linear RGB through a 32-bit EXR and a lossless PFM copy. Each 600 × 450 frame contributes 7,845 pixels per disk, inside a 50 px radius. Lua isolates each stored mip in a one-level cube, measures it once, then interpolates adjacent levels in linear light. This lets the search score many curves without compiling another shader. A separate GPU capture uses the complete cube.

The [original chart](img/grid-ibl-before.png) predates both corrections. To keep the mip fit independent of multiple scattering, Lua binds black irradiance while retaining the HDR radiance cube. These pure metals have no diffuse base, so only the first reflection remains. The single-scatter PNG and [mip measurements](OPENPBR_IBL_MEASUREMENTS.csv) reproduce the calibrated baseline byte for byte. Restoring the matching irradiance cube gives the production result.

For the shape score, scale each disk to the mean luminance of its Cycles disk and divide the luminance error norm by the Cycles norm. Fit the RMS of these scores. Also report the **unscaled linear RMSE** to expose energy loss. The 256 px training run refines bias and slope in steps of 0.1, 0.01 and 0.001. The 64 and 128 px bakes set the small-face correction, and 512 px sets the large-face correction, in steps of 0.1. Seed 19 moved bias and slope by 0.001 and left both size terms unchanged.

### GGX multiple scattering

**[Inspect the bottom-right sphere](OPENPBR_SPHERE_GRID.html#energy)** at roughness 1. In a rough surface, light reflected by one microfacet can strike another before escaping. The single-scatter model loses those paths. Sampling the same radiance mip more often cannot restore their energy. The correction leaves silhouette coverage, probe filtering, exposure, direct lights and legacy PBR unchanged.

| Roughness | Cycles mean | Single mean | Compensated mean | Linear RMSE, single → compensated |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0.360536 | 0.361569 | 0.361570 | 0.113848 → 0.113848 |
| 0.8 | 0.321499 | 0.208045 | 0.298058 | 0.137271 → 0.063825 |
| 1 | 0.257311 | 0.127442 | 0.226561 | 0.142064 → 0.041502 |

These are scene-linear luminances on the Forward street grid at 256 px per face. At roughness 1 the RMSE falls by 70.8%, with a remaining mean deficit of about 12%. The mirror stays at 100.3% of Cycles. The [120 measurements](OPENPBR_IBL_ENERGY.csv) cover ten sets across five face sizes and two HDRs. Aggregate RMSE decreases on every set. On the interleaved validation grid it falls from 0.10319 to 0.08195 at 256 px and from 0.08102 to 0.05432 at 1024 px. On the separate blue sky it falls from 0.04132 to 0.02921. Using seed 19 for Cycles changes the rough-metal ratio by less than 0.01 percentage point.

The [shader](../core-package/core/shader/openpbr.sh) adapts [Fdez-Agüera, equation 14](https://jcgt.org/published/0008/01/03/paper.pdf) to the existing split-sum lookup. With LUT coefficients `A, B` and cosine-averaged Fresnel reflectance `Favg`, the fraction available for another reflection is approximately `p = (1 − A − B) × Favg`. The additional reflectance is `first × p / (1 − p)`, evaluated per channel with numerical bounds. The metal average includes the F82 tint correction before clipping. For dielectrics the full untinted reflection attenuates the diffuse base so the two lobes share one energy budget.

The [fragment shader](../core-package/core/shader/openpbr_fs.sc) keeps the first reflection directional and uses the existing cosine-weighted irradiance for the broader return. In AAA the first term includes SSR, the second uses the same irradiance as diffuse shading, and the specular scale applies to both. Ambient stays diffuse-only. Indirect occlusion applies once to the sum. This adds arithmetic without extra texture reads, shader variants, material parameters or renderer passes.

#### Uniform environment check

| [Before · Forward](img/grid-furnace-single-forward.png) | [Compensated · Forward](img/grid-furnace-forward.png) | [Compensated · AAA](img/grid-furnace-aaa.png) |
| --- | --- | --- |
| ![Rough white metals darken in the single-scatter model](img/grid-furnace-single-forward.png) | ![All twelve white materials return the same level in Forward](img/grid-furnace-forward.png) | ![AAA preserves the interior level with some residual screen-space variation near the edges](img/grid-furnace-aaa.png) |

The [white furnace comparison](OPENPBR_SPHERE_GRID.html#furnace) uses constant radiance and irradiance of 0.5 to leave headroom. The rows contain white metals, dielectrics and a 50% mixture. Both roughness inputs run through 0, 0.3, 0.8 and 1. Divide the linear RGB result by 0.5 and compare with 1 at each center and 36 pixels to either side. The maximum absolute error over these 36 positions falls from 0.690582 to 0.000001 in Forward and from 0.690674 to 0.015137 in AAA. AAA uses frame 63 with fresh history. Some screen-space variation remains near the silhouettes, outside the sampled positions.

A separate draw checks metals with zero specular weight or zero indirect occlusion. All sampled channels stay black in both paths. Keeping these controls separate prevents them from reflecting in the white materials in AAA.

The [F82 tint comparison](OPENPBR_SPHERE_GRID.html#tint) rotates the specular RGB values `(1, 0.5, 0)` across three rows of white metals. The mirror centers stay neutral. At roughness 1 the top-right sphere returns normalized RGB `(1.000, 0.865, 0.762)` in [Forward](img/grid-tint-forward.png) and `(0.998, 0.863, 0.760)` in [AAA](img/grid-tint-aaa.png). This checks channel ordering and the untinted channel. The absolute tint response, grazing angles and the direct-light model still need independent reference tests.

### Dependence on probe resolution

**The same HDR produces different reflections when baked at different sizes.** [Compare 64 and 1024 px](OPENPBR_SPHERE_GRID.html#resolution) with a fixed camera, geometry and material grid. All images and scores in this section isolate single scattering. The [asset compiler](../tools/assetc/assetc.cpp#L1452) uses cmft with gloss scale 20 and bias 0. Its [default nine levels](https://github.com/ejulien/cmft/blob/3b89802247a85e35cd3e15aab14aadd9ac2dd403/src/cmft_cli/cmft_cli.h#L530) are limited by the face size. The [filter](https://github.com/ejulien/cmft/blob/3b89802247a85e35cd3e15aab14aadd9ac2dd403/src/cmft/cubemapfilter.cpp#L1811) distributes specular power across those levels and [limits the filter angle](https://github.com/ejulien/cmft/blob/3b89802247a85e35cd3e15aab14aadd9ac2dd403/src/cmft/cubemapfilter.cpp#L2095) according to the current texel footprint. A 512 px probe ends at 2 × 2, while a 256 px probe ends at 1 × 1.

| 512 px · original OpenPBR | 512 px · calibrated OpenPBR |
| --- | --- |
| [![The bottom-right sphere renders black at roughness one](img/grid-ibl-512-before.png)](img/grid-ibl-512-before.png) | [![All twelve spheres receive radiance with the bounded lookup](img/grid-ibl-512.png)](img/grid-ibl-512.png) |

**Look at the bottom right.** At roughness 1 the old shader requested level 10. Only levels 0–8 were baked. [Texture loading](../harfang/engine/render_pipeline.cpp#L1177) passes a Boolean mip flag to the cube constructor. A full 512 px chain would include level 9. On Metal this disk was black in two runs, also with the BRDF fix alone. OpenPBR now limits the requested LOD to the last level written by the current assetc recipe.

The [legacy PBR shader](../core-package/core/shader/pbr_fs.sc#L231) still uses a multiplier of 10. Two separate Forward runs on Metal reproduced black reflections at roughness 0.9, 0.95 and 1 with both 512 and 1024 px faces. The [manual shows the 256 and 512 px captures](../docs/manual/assets.html#image-based-lighting-probes) and explains how to set the face size in Studio. Add this case to the automated pipeline checks when revising the prefilter.

For face width `S` and perceptual roughness `r`, the fitted curve is

```text
last = min(8, floor(log2(S)))
ratio = min(1, 256 / S)
correction = 0.1 * (8 - last) + 0.6 * (1 - ratio²)
lod = clamp(last - 0.313 + 1.391 * log2(max(r, 0.0001)) + correction, 0, last)
```

Below 256 px each halving removes one level. Above 256 px the level count stays fixed, so the correction uses the change in texel solid angle as an approximation. This is an empirical model of the bundled prefilter. ESSL 1.00 lacks a cube size query and assumes 256 px. Custom mip layouts require separate calibration.

The [per-sphere measurements](OPENPBR_IBL_MEASUREMENTS.csv) cover 12 additional roughness values for validation (`.025, .075, .125, .175, .225, .275, .35, .45, .55, .65, .75, .9`). The 1024 px bake and the second HDR also stay outside the fit. **Old** below reconstructs `min(10r, last)` with the corrected BRDF table to isolate the curve and exclude missing mip reads. **GPU** uses the calibrated shader. Each pair in the table gives old → GPU. The final column compares each bake to its own 256 px counterpart, independently of Cycles. The CSV column `best_lod` is a diagnostic search per disk at 1/64 mip steps. The fitted curve enforces a sharp mirror even when Cycles pixel filtering favors extra blur.

| HDR and face width | Stored levels | Shape error vs Cycles | Linear RMSE vs Cycles | Linear RMSE vs 256 px |
| --- | ---: | ---: | ---: | ---: |
| [Street · 64](img/grid-ibl-64.png) | 7 | 0.29143 → 0.23867 | 0.14883 → 0.12112 | 0.17644 → 0.05509 |
| Street · 128 | 8 | 0.30881 → 0.20773 | 0.16050 → 0.10965 | 0.08891 → 0.02358 |
| Street · 256 | 9 | 0.37050 → 0.18668 | 0.18892 → 0.10319 | Reference |
| Street · 512 | 9 | 0.39253 → 0.12746 | 0.20011 → 0.08835 | 0.05012 → 0.04561 |
| [Street · 1024](img/grid-ibl-1024.png) | 9 | 0.40629 → 0.11907 | 0.20390 → 0.08102 | 0.06421 → 0.05730 |
| Blue sky · 128 | 8 | 0.21169 → 0.13498 | 0.05485 → 0.04132 | Separate HDR |

Individual roughnesses can still regress. At 0.75 on the 256 px street probe the shape error increases from 0.245 to 0.267. [Multiple scattering](#ggx-multiple-scattering) recovers much of the missing energy on rough metals. The width and direction of the first reflection still depend on the probe filter.

**Follow-up for the rendering pipeline.** Have assetc record the actual level count, filtering convention and roughness of each level. Preserve this information through texture loading and expose the usable range to both shaders. Evaluate a GGX prefilter with an explicit target roughness per level and a versioned fallback for existing cubes. Retain the five-size test, including the upper endpoint and legacy PBR. This iteration changes only the OpenPBR shader and its tests and documentation.

### Reproduce the HDR checks

Run from the repository root with the same prerequisites as the Blender checks above and a matching Lua 5.4 installation. The first command only needs the stored PNGs, NumPy and Pillow. The remaining steps use the compiled tutorial assets and a writable temporary directory.

```sh
python3 harfang/tests/openpbr_grid_compare.py --tutorial
out=$(mktemp -d)
blender -b --factory-startup --disable-autoexec --python-exit-code 1 \
    -P harfang/tests/openpbr_ibl_blender.py -- "$out" --samples 256 --seed 0
assetc "$out/probes" "$out/probes_compiled" -api MTL -platform osx
lua harfang/tests/openpbr_ibl.lua tutorials/resources_compiled "$out" "$out/results" --check
```

Lua writes `openpbr-ibl.csv`, `openpbr-energy.csv`, temporary one-level cubes and the captured PNGs. Omit `--check` to fit a candidate, then update `OpenPBRProbeLod`, recompile and verify. Empty disks fail even in fit mode. With `--check`, the following conditions apply.

- The single-scatter fit must reduce aggregate shape and linear error on each set, avoid increasing cross-size RMSE and stay within 2% relative RMS of the full-cube GPU capture.
- Compensation must reduce aggregate linear RMSE on each set. On the 256 px street chart the mirror and roughest metal must come within 10% and 20% of the respective Cycles means.
- Both render paths must pass the uniform environment and black controls within 0.02 per normalized channel. The tint test requires a neutral mirror, a unit untinted channel and ordered channels separated by more than 0.02 at roughness 0.8 and 1. Running the same test with the previous shader at `a8910de` fails as expected.

These are local regression checks on Metal. Full OpenPBR qualification remains open.

## Delivery sequence

**HARFANG 4.0.0 is the proposed release target.** The measurements here use 3.5.0 builds from `render-accurate`. Before changing any defaults, load a 3.x project with its original PBR materials and Reinhard settings, then compare it with a fresh project using the [linear AAA profile](SPECS_FORWARD_AAA_COLOR_CALIBRATION.md#recommended-default). Document any conversion the user must make, including how to rebuild the core shaders and how the [transparent pass](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md) affects existing tints.

Each milestone ends with evidence from both render paths. Work on USD conversion can proceed alongside the shader once the parameter mapping is agreed.

| Milestone | Work | Evidence required to proceed |
| --- | --- | --- |
| 0. Establish the baseline | Freeze the OpenPBR inputs, generate the small scene, render independent references and measure `pbr.hps`. Run the USD import checks below. | Two repeatable baseline runs, calibrated tolerances, a list of import losses and a deliberately wrong reference that fails comparison. |
| 1. Prove integration | Add the four shader files and a shared lighting implementation. Render the default material, gray card, copper and an emissive patch alongside legacy PBR. | All ten configurations compile. Both paths show the expected highlights and shadows. Legacy-only captures remain within measured repeatability. No renderer changes. |
| 2. Qualify opaque materials | Complete the opaque inputs, textures, normal mapping, skinning, probes, AAA attributes and temporal tests. Reproduce the first Playground materials. | Publish the first coverage matrix, image comparisons and cost against PBR for each backend. Only passing rows qualify. |
| 3. Add layered materials | Introduce coat, fuzz, anisotropy and thin film one at a time. Measure each addition with its weight at zero and at full strength. | Approve each layer separately for direct light, image-based lighting (IBL) and AAA. Record the error from representing several lobes with one SSR roughness. |
| 4. Decide on light transport | Test partial coverage, thin walls, thick transmission, dispersion and subsurface scattering on isolated fixtures. Compare the best shader-only result with a reference. | For each unresolved case, publish the failing image and the missing data. Decide whether to retain a documented approximation or propose a separate renderer change. |
| 5. Release and maintain | Ship a paired forward/AAA tutorial, parameter guide, conversion notes, measurements and regression tests. | A clean SDK install reproduces the claimed results. Each published claim names its version, scope, paths and backends. |

## Mixed scene integration

The [Lua probe](../harfang/tests/openpbr_probe.lua) builds this scene in memory using only the compiled core package. Both shots use a directional light, a spotlight, both shadow maps and the bundled HDR probe. The top row shows the OpenPBR defaults, an 18% diffuse gray card, polished copper and a white emissive card. The bottom row shows legacy PBR blue, OpenPBR blue with the same base RGB and roughness, a rough orange dielectric and rough copper. The copper colors are illustrative.

| Classic forward | Forward AAA with the linear display curve |
| --- | --- |
| [![Forward material grid with two blue spheres, a diffuse orange sphere, gray and emissive cards and two copper finishes](img/openpbr-mixed-forward.png)](img/openpbr-mixed-forward.png) | [![AAA grid with the orange and blue spheres reflected in the polished copper](img/openpbr-mixed-aaa.png)](img/openpbr-mixed-aaa.png) |

The orange reflection on the lower rim of the polished copper shows the screen-space contribution in AAA. The two blue materials differ even in classic forward. The new direct diffuse term includes the Lambert normalization factor `1/π` and the existing PBR light response uses a different normalization. The [display calibration](SPECS_FORWARD_AAA_COLOR_CALIBRATION.md) only aligns the output curve.

### Reproduce the checks

Build the Lua module and core assets from this branch. From the repository root, with the module on the Lua search path, run the following commands on a Mac with Metal.

```sh
assetc core-package /tmp/hg-openpbr-assets -api MTL -platform osx
lua harfang/tests/openpbr_probe.lua /tmp/hg-openpbr-assets /tmp/hg-openpbr-images
```

The run used an Apple M3 Pro and the runtime at `f844db0` with the calibrated shader in this revision. Each shot captures frame 63 at 1024 × 512 in RGBA8 with D24, no MSAA and fixed scene time. AAA starts with fresh history and uses half-resolution SSGI and SSR, two samples, TAA weight 0.1, exposure 1 and gamma 2.2. Bloom, motion blur and sharpening are off. Both PNGs repeated byte for byte in a second process. The original PBR tutorial captures also remained byte-identical in both paths.

| Metal check | Forward | AAA |
| --- | ---: | ---: |
| Largest sampled RGB code difference between omitted and explicit defaults | 0 | 0 |
| White emission at 25 cd/m², center RGB | 136, 136, 136 | 136, 136, 136 |
| Tinted dielectric at normal incidence, center RGB | 126, 121, 115 | 126, 121, 115 |
| Base, ORM and emission maps at normal incidence, center RGB | 144, 99, 201 | 144, 99, 201 |
| Samples darkened by directional shadows alone | 8,376 | 8,701 |
| Samples darkened by spot shadows alone | 8,891 | 9,172 |
| Samples darkened with both shadow maps | 11,296 | 11,824 |

The direct checks disable indirect light on a flat card at roughness 1. Diffuse intensity π and specular intensity 4π cancel the respective normal-incidence denominators. For IOR 1.5 the expected linear result is `0.96 × 0.18 + 0.04 × tint`. The textured control replaces the constant inputs, uses specular weight 0.25 and adds mapped emission. Each control allows one RGB code of error. Changing only the default base RGB to 0.15 in an isolated HPS copy made the defaults check fail by 135 codes in classic forward.

The shadow check samples every fourth pixel along each axis and counts green-channel drops of at least four codes from the unshadowed image. Each light must affect over 100 samples. This exercises all ten configurations, including the AAA prepass and depth pass. A separate check catches wraparound of the BRDF lookup at normal incidence on the orange sphere.

### Material setup and limits

#### Editing the grid in Studio

Open `materials/materials_openpbr.scn` in the tutorial project and expand **Object → Material 0**. The [OpenPBR descriptor](../core-package/core/shader/openpbr.hps) defines twelve controls in three sections using the [material inspector fields](../docs/manual/pipelineshader.html#material-inspector-fields) convention. Existing projects need the updated descriptor in their own `core/shader` folder and a Studio build that reads these fields.

| `shiny_red` · constants | `rocks` · base and ORM textures |
|---|---|
| ![OpenPBR inspector for the red sphere with all twelve controls enabled](img/openpbr-inspector-red.png) | ![OpenPBR inspector for the rock sphere with base color, metalness and specular roughness disabled](img/openpbr-inspector-rocks.png) |

These macOS captures use the same Studio build and scene. The capture fixture selects each node and scrolls to the material. The greyed values on the right are the stored fallbacks. Removing the corresponding texture makes them editable again. Opacity and indirect occlusion still scale the sampled values. The emission map also multiplies the color and luminance. The reserved fourth component of each specular uniform stays hidden.

#### Setting the same uniforms in Lua

```lua
local program = hg.LoadPipelineProgramRefFromAssets("core/shader/openpbr.hps", res, hg.GetForwardPipelineInfo())
local copper = hg.CreateMaterial(program)
hg.SetMaterialValue(copper, "uOpenPBRBaseColor", hg.Vec4(0.95, 0.55, 0.35, 1))
hg.SetMaterialValue(copper, "uOpenPBRBase", hg.Vec4(1, 0, 1, 1))
hg.SetMaterialValue(copper, "uOpenPBRSpecular", hg.Vec4(1, 0.22, 1.5, 0))
hg.UpdateMaterialPipelineProgramVariant(copper, res)
```

The [41-input manifest](OPENPBR_SURFACE_INPUTS.csv) records the [1.1.2 node](https://github.com/AcademySoftwareFoundation/OpenPBR/blob/v1.1.2/reference/open_pbr_surface.mtlx) defaults, domains, units, uniform channels and test scope. **Checked** means the named case has a numerical assertion. **Exercised** means the value contributed to a render. The mixed scene uses opaque materials. The [tutorial grid](#tutorial-sphere-grid) also exercises tangent-space normals and partial opacity. Skinning has compilation coverage only. The shader does not yet support anisotropy, coat, fuzz, thin film, transmission or subsurface scattering.

Use linear sRGB primaries for this fixture. Convert other color spaces offline. The base texture supplies sRGB color and linear alpha, while ORM, normal and emissive textures carry linear data. The fourth component of `uOpenPBRBase` scales indirect lighting only. One scene-linear unit corresponds to 100 cd/m² of white emission by convention. To reproduce a legacy linear `uSelfColor.rgb` without a texture, place its RGB in `uOpenPBREmission.rgb` and set `.w` to 100.

The [shared lighting functions](../core-package/core/shader/openpbr.sh) implement [energy-preserving Oren–Nayar](https://arxiv.org/abs/2410.18026), isotropic GGX with height-correlated Smith visibility, weighted dielectric Fresnel and F82-tint for metals. The minimum microfacet width is 0.0025. Direct specular lighting uses single scattering. Indirect lighting uses the [calibrated probe lookup](#hdr-probe-calibration), a view-angle approximation for metal tint and [GGX multiple scattering](#ggx-multiple-scattering). Dielectric layering remains approximate. Wider white-furnace coverage, grazing response and independent OpenPBR reference images are still required before a conformance claim.

All 320 vertex/fragment pairs compiled for each of Metal, GL, GLES and Vulkan with the local macOS toolchain. Only Metal was rendered. On Metal the 640 OpenPBR binaries totaled 6,669,312 bytes with multiple scattering, up from 6,454,016 bytes with probe calibration alone. PBR totaled 6,016,336 bytes in the same build. These figures measure package size. GPU timings remain open.

## Visual baseline for the existing PBR shader

Four full frames and two details establish a starting point for milestone 0. Each PNG was reproduced byte for byte in a second process on the same machine. Compare future builds with the same render path. Classic forward and AAA apply different lighting and display transforms, so a difference between paths cannot establish an OpenPBR error.

### Textured materials and transparency

The [tutorial scene](../tutorials/resources/materials/materials.scn) uses twelve spheres, a backing plane, a shadow-casting spotlight and the bundled environment probe. Both captures use the scene's original camera and materials. Select an image to inspect the full-resolution PNG.

| Classic forward · `pbr.hps` | Forward AAA · `pbr.hps` |
| --- | --- |
| [![Twelve textured spheres in classic forward, with the environment visible in the polished surfaces](img/pbr-materials-forward.png)](img/pbr-materials-forward.png) | [![Same spheres in AAA, with a red reflection below the rusted metal sphere and softer shadows](img/pbr-materials-aaa.png)](img/pbr-materials-aaa.png) |

The mirror-like sphere in the middle row, third column, uses [alpha blending with opacity 0.468](../tutorials/resources/materials/materials.scn#L896-L901). Its center pixel at `(730, 450)` changes from RGB `(80, 84, 90)` to `(113, 110, 109)`. The AAA run loaded basic configuration 3 alongside opaque configuration 7. A [controlled emissive test](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md#measured-failure-and-reference) isolates the output encoding error before post-processing.

### Reflection control

Changing only the base color of `shiny_red` from red to blue changed the reflection on the rusted metal sphere directly above it in AAA. Both details show the same 360 × 288 pixels starting at `(810, 408)`.

| AAA · original red sphere | AAA · blue control |
| --- | --- |
| [![Red reflection on the lower rim of the rusted metal sphere](img/pbr-aaa-reflection-red.png)](img/pbr-aaa-reflection-red.png) | [![Blue reflection on the same rim after changing the sphere below it](img/pbr-aaa-reflection-blue.png)](img/pbr-aaa-reflection-blue.png) |

At `(990, 554)` on the metal rim, AAA changed from RGB `(145, 26, 25)` to `(27, 26, 125)`. Classic forward returned `(72, 66, 60)` in both runs. This gives a repeatable check for the influence of nearby geometry. Separating SSR from SSGI requires another test with those contributions isolated.

### Roughness and metalness

For the second pair, the capture program aligned the same spheres on a regular grid and replaced their materials in memory. All spheres use linear base RGB `(0.65, 0.24, 0.08)`, full opacity, occlusion 1, zero emission and no textures. The camera, spotlight, probe and plane are unchanged.

**Columns** increase roughness from left to right through **0.08, 0.30, 0.55 and 0.85**. **Rows** increase metalness from top to bottom through **0, 0.5 and 1**.

| Classic forward · `pbr.hps` | Forward AAA · `pbr.hps` |
| --- | --- |
| [![Classic forward grid with increasing roughness across four columns and increasing metalness across three rows](img/pbr-grid-forward.png)](img/pbr-grid-forward.png) | [![Same grid in AAA, with dark reflections along the rims of the lower metallic spheres](img/pbr-grid-aaa.png)](img/pbr-grid-aaa.png) |

The bottom row shows the probe reflection broadening as roughness increases. The roughest metal has a visibly mottled upper-left rim in AAA. Revisit that region with the camera moving to separate stable shading from temporal noise. These static captures establish repeatability at one frame index only.

### Capture conditions

| Setting | Recorded value |
| --- | --- |
| Runtime | Installed HARFANG 3.5.0 C++ SDK, Apple M3 Pro, macOS 14.1, Metal verified at runtime |
| Inputs | Fresh `assetc -api MTL -platform osx` build of `core-package/core` and `tutorials/resources/materials` under one asset root. All 1,011 outputs processed without failure. |
| Frame | `SubmitSceneToPipeline` with horizontal camera FOV, fixed scene time, 128 frames per process, capture at index 127. Offscreen 1200 × 900 RGBA8 and D24, no MSAA. |
| AAA | Half-resolution SSGI and SSR, `sample_count = 2`, TAA weight 0.1, tone mapping on, exposure 1, gamma 2.2. Motion blur, bloom, depth of field and sharpening disabled. |
| Readback | RGB channels saved directly from the final target, without the framebuffer alpha channel, so the document background cannot blend the transparent sphere again. Pixel coordinates start at the upper left. |

The comparison covers the legacy shader on Metal. OpenPBR accuracy, performance, other backends and the USD Playground still require the tests below.

## Renderer contract for milestones 1–3

Author `openpbr.hps`, `openpbr_vs.sc`, `openpbr_fs.sc` and `openpbr_varying.def` in [`core-package/core/shader`](../core-package/core/shader). Keep the BRDF and layer functions in a private include shared by both paths. Start from the vertex, shadow and output conventions in [`pbr_vs.sc`](../core-package/core/shader/pbr_vs.sc) and [`pbr_fs.sc`](../core-package/core/shader/pbr_fs.sc). Leave the legacy program, shared pipeline headers, C++ submission code, pass order, render targets, asset formats and bindings unchanged.

[Pipeline configurations](../harfang/engine/forward_pipeline.cpp) and [scene submission](../harfang/engine/scene_forward_pipeline.cpp) already select the following variants.

| Configuration | Shader obligation | Regression case |
| --- | --- | --- |
| 0 · `FPS_AttributeBuffers` | For opaque geometry, write view-space normal and `vProjPos.z` to `attr0`. Write current minus previous unjittered NDC position in `attr1.xy`, perceptual roughness in `.z` and zero in `.w`. | Static camera, moving rigid object, skinned mesh and camera pan. Check motion vectors and disocclusions. |
| 1–4 · `FPS_Basic` | Preserve classic output encoding, currently a power of `1/2.2` in PBR. Evaluate lighting in linear space before encoding. | Exercise no shadows, directional only, spot only and both. Check fog, normal maps and probe orientation. |
| 5–8 · `FPS_Advanced` | Write linear HDR for AAA opaque geometry. Use SSGI for irradiance and blend probe radiance with SSR by its confidence. Keep tone mapping and gamma in [compositing](../core-package/core/shader/compositing_fs.sc). | Repeat all shadow combinations. Compare probe-only diagnostics with active SSGI and SSR, then inspect TAA in motion. |
| 9 · `DEPTH_ONLY` | Preserve positions and skinning. If binary cutout is enabled, use the same coverage test in depth, attributes and color. | Compare the visible silhouette with both shadow maps. |

**Transparent AAA draws require linear RGB.** `SubmitAAAScene` uses `FPS_Basic` for these draws into the HDR framebuffer. The [forward pass context](SPECS_FORWARD_PIPELINE_PASS_CONTEXT.md) exposes the pass and required RGB encoding without adding shader variants. The new shader uses `ForwardEncodeRGB` and requires no further renderer changes. Keep binary cutouts on the opaque path. Before qualifying blended OpenPBR materials in AAA, verify linear blending with the emissive test. Refraction through other objects remains a separate transport problem.

### Cost and resource limits

- [`forward_pipeline.sh`](../core-package/core/shader/forward_pipeline.sh) reserves texture stages 8–15 for probes, screen-space results, the BRDF lookup table, noise and shadows. Keep material inputs in 0–7. Retain the recognized samplers `uBaseOpacityMap` (0), `uOcclusionRoughnessMetalnessMap` (1), `uNormalMap` (2) and `uSelfMap` (4). Allocate additional stages only after checking target limits.
- [`assetc`](../tools/assetc/assetc.cpp) enumerates every [feature state](../harfang/engine/render_pipeline.cpp) for every configuration. Four optional maps and skinning give `2^5 × 10 = 320` program pairs per backend. One more binary feature doubles that to 640. Start with the same five flags. Use material weights for layers and measure branch cost before adding permutations. The existing PBR descriptor omits `OptionalAlphaCut` despite the fragment shader guard.
- A clean, isolated Metal build of the current PBR sources with installed `assetc -api MTL -platform osx -job 4` produced **320 vertex and 320 fragment binaries**, 5,943,504 bytes combined. This gives a packaging baseline. Runtime GPU cost still needs measurement.

### Material semantics

Use the [parameter table](https://github.com/AcademySoftwareFoundation/OpenPBR/blob/v1.1.2/parametrization.md.html) and the [MaterialX reference node](https://github.com/AcademySoftwareFoundation/OpenPBR/blob/v1.1.2/reference/open_pbr_surface.mtlx) at tag `v1.1.2` (`51b14a8`). Generate a test manifest covering **all 41 inputs**. For each, record type, default, domain, unit, texture interpretation, HARFANG uniform/channel, test case and result in each path. Keep MaterialX and USD tooling offline.

| Scope | Implementation and checks |
| --- | --- |
| Opaque base and specular | Mix dielectric and metal using `base_metalness`. Distinguish diffuse roughness from specular roughness. Evaluate energy-preserving Oren–Nayar diffuse, GGX reflection, dielectric Fresnel from IOR and metal edge tint from `specular_color`. Test weights, grazing angles and rough-surface energy loss. |
| Geometry and emission | Support geometric and mapped normals, an unperturbed tangent frame and opaque coverage. Convert `emission_luminance` in cd/m² with one documented scene calibration. Multiply by HDR `emission_color` and attenuate emission under coat and fuzz. |
| Layers and directional response | Attenuate the substrate under coat, account for coat absorption and darkening, then add fuzz above it. Test separate base and coat normals, tangents and anisotropy, including meshes without a normal map. Test thin film at varying angles and thicknesses in µm. |
| Transport and partial opacity | Track `geometry_opacity` separately from `geometry_thin_walled`, `transmission_*` and `subsurface_*`. Test absorption against thickness, scatter, dispersion and thin-sheet transmission. Convert default centimetres for transmission depth and subsurface radius to world units once. |

Declare OpenPBR-specific `Vec4` or `Color` defaults in the HPS file. For example, the default base RGB is 0.8, metalness 0, specular roughness 0.3 and IOR 1.5. Test omitted versus explicit defaults. The legacy `CreateMissingMaterialProgramValues` supplies different values. After changing maps or flags, call `UpdateMaterialPipelineProgramVariant`.

For the mixed-scene test, create a second material with `LoadPipelineProgramRefFromAssets` and `CreateMaterial`. Map base RGB, ORM green and ORM blue to `base_color`, `specular_roughness` and `base_metalness`. Keep the original material intact. Document the chosen conversion from `uSelfColor` to luminance and color. The legacy shader carries no physical luminance unit.

Respect source color metadata, including the OpenPBR default of ACEScg. Convert to one declared linear working space. Decode color textures once, keep scalar maps, opacity and normals linear, and apply each authored multiplier once. A connected MaterialX image can supply the input directly. Multiplying it by the unconnected default would change the material. Treat occlusion as a HARFANG lighting option and disable it for physical tests. Follow the [texture composition roadmap](ROADMAP_TEXTURE_COMPOSITION_AT_IMPORT.md) for channel packing.

## Reference scenes

### OpenPBR Shader Playground via USD

Use the [DPEL v1.1 release](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/tree/v1.1) (`50afea1`, about 1.94 GB). Version 1.1 identifies the asset release. The shader target remains 1.1.2. Keep the download in a separate cache, record its checksum and review the ASWF Asset License before redistributing any source or derived asset. The [maintainers document differences between renderers](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/README.md). Use their images for visual review and generate matched references for measurements.

**Start with the existing importer.** At [`302d195`](https://github.com/harfang3d/usd-importer/blob/302d1954c693072de208dcf6b9b53929c0bca16d/usd_importer.cpp#L522-L594), it reads direct bindings, looks for a default surface or `UsdPreviewSurface` and can create a dummy material. [`ExportMaterial`](https://github.com/harfang3d/usd-importer/blob/302d1954c693072de208dcf6b9b53929c0bca16d/usd_importer.cpp#L158-L389) translates preview inputs and `UsdUVTexture`. The `-shader` option changes the program path after translation. It cannot by itself translate an `open_pbr_surface` graph. These findings come from source review. This study did not run the converter on the Playground.

1. Build the converter against the selected HARFANG revision and an OpenUSD installation with [UsdMtlx](https://openusd.org/release/api/usd_mtlx_page_front.html). Open [`ShdrPlygrnd/ShdrPlygrnd_OpenPBR.usda`](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/ShdrPlygrnd/ShdrPlygrnd_OpenPBR.usda) with its sublayers and light payload. Verify Y up, `metersPerUnit = 0.01`, hierarchy, instances, subset membership, winding and mesh counts against the composed stage.
2. Compare the effective USD binding for each prim or subset with the exported material. Add a narrow offline translation step to the converter or its test harness. Resolve the MaterialX surface, constants, image connections, color spaces and UV primvars **before** mesh export. The importer currently [discovers UV sets through texture connections](https://github.com/harfang3d/usd-importer/blob/302d1954c693072de208dcf6b9b53929c0bca16d/usd_importer.cpp#L271-L291). Replacing a dummy material later can leave the mesh without UVs.
3. Preserve a mapping from USD paths to HARFANG objects and slots. Resolve the tiles actually used by each mesh. The [existing fallback to tile 1001](https://github.com/harfang3d/usd-importer/blob/302d1954c693072de208dcf6b9b53929c0bca16d/usd_importer.cpp#L1012-L1041) can hide missing UDIM tiles. Bake supported graph operations offline where necessary. Report every substituted material, unsupported node, missing tile and bake.
4. Validate framing and lighting independently. [Camera and light conversion](https://github.com/harfang3d/usd-importer/blob/302d1954c693072de208dcf6b9b53929c0bca16d/usd_importer.cpp#L742-L798) uses vertical aperture directly as a perspective angle and maps distant lights to spots. Reconstruct the camera from aperture and focal length, check landmarks and match lights and probes in both renderers. Mark any relit shot explicitly.

| First Playground cases | Required observation |
| --- | --- |
| [Screw](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/ShdrPlygrnd/materials/screw_mesh.mtlx) and [bulb](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/ShdrPlygrnd/materials/lampBulb.mtlx) | Recover roughness 0.2 on the screw and emission luminance 70 on the bulb. Check values before rendering. |
| [Metal tools](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/ShdrPlygrnd/materials/toolsMetal.mtlx) | Verify `st`, tile coverage, base color, metalness, roughness and normal channel operations against a UV diagnostic render. |
| [Ceramic mug](https://github.com/DigitalProductionExampleLibrary/OpenPBRShaderPlayground/blob/v1.1/ShdrPlygrnd/materials/ceramicMug.mtlx) | Compare the coat mask, fuzz and anisotropy after milestone 3. Flag a simplified earlier version as a separate fixture. |

Require zero unexplained substitutions inside each scored region. If import fails, retain the failure in the report, test the same material independently on the small scene and withhold the USD integration claim.

### Small Blender scene for automated tests

Extend the [Blender reference](#blender-reference) with a beveled plate, a skinned strip and a moving occluder. Store camera transforms, lighting, texture hashes, per-object masks and OpenPBR parameters in one manifest. Generate the HARFANG and reference materials from that manifest so the shader tests can run independently of USD. Keep the native OpenPBR node explicit throughout the test.

- Begin with the upstream [MaterialX examples](https://github.com/AcademySoftwareFoundation/OpenPBR/tree/v1.1.2/examples) for default, gray card, copper, car paint, velvet and glass. Keep unsupported cases visible in the report. Sweep roughness from 0 to 1, metalness through 0, 0.5 and 1, and IOR through 1, 1.33, 1.5 and 2.
- Render a single directional light, a uniform white environment, a directional HDR probe and a mixed shadowed setup separately. Add a fixed camera orbit. Use the same geometry with constant inputs and with equivalent textures to catch packing, gamma and multiplier errors.
- Generate scene-linear EXR references using the pinned MaterialX graph and a versioned renderer, initially [MaterialX GlslRenderer](https://github.com/AcademySoftwareFoundation/MaterialX/blob/main/source/MaterialXRenderGlsl/GlslRenderer.h) with a floating-point target. Check its active node version and supported lobes. Use a converged OpenPBR path-traced reference for transport that the raster reference cannot represent. Record renderer settings, sample convergence, light units, working space and exposure.

Keep authoring files, generated scene inputs, per-backend `assetc` output and reports separate. Compile the canonical package with its `core/` prefix intact. Mount only compiled resources at runtime. Synchronize tutorial assets via [`tools/sync_core_package.cmake`](../tools/sync_core_package.cmake) and run its default parity check before release.

## Validation and benchmark protocol

Use the [classic](../tutorials/scene_pbr.lua) and [AAA](../tutorials/scene_aaa.lua) submission paths. Adapt the [AAA capture test](../harfang/tests/gaussian_aaa_probe.lua) and [timing loop](../harfang/tests/gaussian_splat_benchmark.lua) under `harfang/tests`. Start with Metal on macOS and D3D11 on Windows. Verify the actual backend. Qualify other targets individually.

### 1. Measure the material response

Render the shared lighting functions to a floating-point target in a test-only program, before display encoding, fog, ambient light or temporal effects. Match incident radiance, surface orientation and view direction across implementations. Set diffuse and specular light colors equal and the global AAA specular multiplier to 1. Check direct light separately from IBL. The existing split-sum lookup and probe mip selection need validation for every added lobe.

Apply the [white furnace tests](https://academysoftwarefoundation.github.io/OpenPBR/#model/whitefurnacetesting) to energy-preserving configurations. A white dielectric and a white metal under unit illumination should each return unit radiance across roughness and viewing angle. Test black, grazing and near-mirror limits separately. Check that IOR 1.5 gives 4% dielectric interface reflectance at normal incidence in air with unit specular weight.

### 2. Measure the integrated image

Capture legacy-only, OpenPBR-only and mixed scenes. Keep separate baselines per backend and path. Compare the classic image after its known transfer function and AAA after its own post-processing. Record the display curve, exposure and gamma with each capture. Run the [forward and AAA calibration chart](SPECS_FORWARD_AAA_COLOR_CALIBRATION.md#measured-chart-response) before attributing a brightness shift to the material. In AAA, `use_tonemapping = false` still leaves temporal and other effects upstream of the copy. Use the isolated test above for BRDF measurements.

Reset AAA history between variants, replay identical frame indices and compare fixed phases of the noise and jitter sequence. Measure temporal luminance deviation on static patches and the number of frames for newly revealed surfaces to settle after the occluder moves. Inspect SSR, SSGI, shadow boundaries and ghosting. Save the reference, result, absolute difference image and per-material statistics. Require the tests to detect a missing map, swapped roughness/metalness channels and a double color decode.

### 3. Measure cost separately

Run the same shots with `pbr.hps` and `openpbr.hps` on their common feature set. For effects absent from PBR, report the incremental cost against OpenPBR with the layer disabled. Lock resolution (initially 1920 × 1080), visible geometry, lights, shadow maps, anti-aliasing, AAA quality and frame sequence. Disable VSync, capture and readback during timing.

Alternate run order for five paired runs with 128 warm-up frames and 512 measured frames each. Report CPU submission and GPU frame time in milliseconds at p50 and p95, valid sample count, draw calls, cold compile time, binary size and first-use stalls. [`GetComputeFrameStats`](../harfang/engine/compute.cpp) reports whole-frame GPU time. Deduplicate timestamps and mark missing timing as unmeasured. Use a GPU profiler to attribute cost to a particular pass.

### 4. Issue a HARFANG qualification report

Calibrate the following **provisional internal limits** against repeatability and reference error in milestone 0. Freeze limits before evaluating the candidate. Any later change requires a reason and a rerun of both baselines.

| Test | Proposed acceptance rule |
| --- | --- |
| Correctness | All expected variants load and draw. No invalid values, missing bindings or silent substitutions. All negative controls fail for the intended reason. |
| Energy | Maximum absolute error of 0.02 per linear RGB channel in the applicable unit white furnace cases. |
| Appearance | For each controlled direct-light material mask, require normalized RGB error `sqrt(sum((test - ref)²) / max(sum(ref²), 1e-8)) ≤ 0.05`. For black patches use absolute RGB RMS error ≤ 0.005 at unit illumination. Inspect highlight position and width. |
| Integration | Require per-path IBL, motion and legacy regression limits from milestone 0. Review Playground crops separately, including a list of excluded materials and why. |
| Performance | For the common opaque workload, target at most +15% GPU p50 and +20% GPU p95 against PBR per path and backend, using the median of paired relative changes. Report absolute deltas too. |

Record **verified, approximated, unsupported, failed or untested** for each input and interaction, separately for forward and AAA. Archive a machine-readable report with source revisions, toolchain, hardware, driver, scene and shader hashes, commands, metrics, images and reviewer decision. Run the small scene on shader changes and the full Playground and performance suite for releases. A failed or unmeasured required test blocks that claim. Keep `pbr.hps` available for rollback.

The [specification](https://academysoftwarefoundation.github.io/OpenPBR/#flexibilityofimplementation) allows implementation trade-offs and defines complete conformance by the ideal physical appearance. [Adobe's FAQ](https://experienceleague.adobe.com/en/docs/substance-3d/general-knowledge/openpbr/openpbr-faq) reports no formal certification process. Publish **HARFANG internal validation against OpenPBR Surface 1.1.2** with the passing scope attached. Reserve a full conformance claim until the entire model and its interactions have evidence in both paths.

## When to reopen the pipeline decision

| Observed failure | First experiment without renderer changes | Possible change if the measured error remains unacceptable |
| --- | --- | --- |
| Two reflection lobes collapse into one | The [car paint example](https://github.com/AcademySoftwareFoundation/OpenPBR/blob/v1.1.2/examples/open_pbr_carpaint.mtlx) has base roughness 0.30 and coat roughness 0.02. [SSR](../core-package/core/shader/ssr_fs.sc) reads one roughness. Test SSR on the dominant lobe and probe lighting on the other. | Evaluate extra attributes and a second reflection evaluation. Measure bandwidth and temporal stability. |
| Bright indirect light stops increasing in AAA | [SSGI](../core-package/core/shader/ssgi_fs.sc) saturates its estimate at 1 and SSR clamps at 32. Sweep a bright probe and the bulb separately. Compare the direct, probe and screen-space contributions. | Review the shared HDR limits and history filters if clipping explains a failed case. Retest legacy PBR for noise and exposure changes. |
| Glass loses the moving background or thickness cues | Compare probe refraction and authored thickness against a checkerboard behind glass. Include overlapping panes. | Evaluate a readable opaque color/depth copy, thickness data and HDR-aware transparent submission. |
| Subsurface color looks right head-on but fails in backlight | Compare a local diffuse approximation and a thickness map on a wedge under a moving light. | Evaluate a separate spatial diffusion pass and material mask. |
| Directional materials fail only under IBL | Test an anisotropic lookup or a material-local correction against several probe rotations. | Revisit probe prefiltering or shared lookup data only after measuring the error and cost. |

Open a separate design proposal only for a reproducible failure that matters to the target scope. Include the smallest missing input or pass, expected image improvement, GPU and memory cost, impact on legacy scenes and an opt-out. Re-run both paths before expanding the published scope.
