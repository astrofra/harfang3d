# geo_ao

`geo_ao` adds a non-overlapping UV1 atlas to a source HARFANG geometry, bakes its self-occlusion on the CPU and optionally connects the map to OpenPBR materials in JSON scenes. The separate [offline dependencies](vendor/README.md) are included in this repository. No editor installation or GPU is required.

## Build and test

In a HARFANG checkout with the usual build dependencies and initialized submodules, enable the optional target. For example, on Windows with a Visual Studio generator and a sibling FABGen checkout, run the following from the repository root.

```powershell
cmake -S . -B build -A x64 -DHG_BUILD_GEO_AO=ON -DHG_FABGEN_PATH=../FABGen
cmake --build build --config Release --target geo_ao
cmake --install build --config Release --component geo_ao --prefix "$PWD/sdk"
python tools/geo_ao/test_geo_ao.py sdk/geo_ao/geo_ao.exe
```

The test uses Python and Pillow. It bakes an inside corner and two slabs of known depth, checks UV orientation, shadow gradients, curvature sign and thickness, verifies material bindings and compares a repeat bake byte for byte. The baker uses a fixed seed and serial chart packing. OpenMP parallelizes ray tracing when available. Floating point results can vary across platforms and compiler versions.

## Bake and connect

```powershell
sdk/geo_ao/geo_ao.exe assets/models/rock.geo --output assets/models/rock_baked.geo `
    --texture assets/models/rock.ao.png --size 512 --padding 4 --samples 64 --distance 10 `
    --asset-root assets --scene assets/levels/cave.scn
assetc assets assets_compiled
```

* Supply an editable `.geo` as input. Specify the same path for `--output` to update it in place. Otherwise keep the source and use the new geometry in the scene. The default texture name is the output stem followed by `.ao.png`.
* The tool writes UV1 per triangle corner and a linear PNG with BC4 metadata and mipmaps. It triangulates polygons with HARFANG's fan convention and preserves UV0, higher UVs, colors, normals, tangent frames, skinning and material indices. Existing UV1 data is protected unless you pass `--replace-uv1`. That switch also permits replacing an existing ambient map binding. Output files at the requested paths are replaced.
* A geometry stores material indices. Scene objects store the shaders and textures. Repeat `--scene` to update all instances in several editable JSON scenes. The input, output and PNG must be under `--asset-root`. Each scene must contain a matching object with a `core/shader/openpbr.hps` material. Matches include the output path so a repeat bake updates existing references. Other shader bindings are preserved. For manual setup, assign the PNG to `uAmbientMap` on stage 6.
* The OpenPBR color pass multiplies the linear red channel sampled on UV1 into the existing indirect occlusion. An unbound map costs no extra texture sample. Keep the ORM on UV0. Copy the updated core shaders into the project and recompile them before opening the scene.

## Curvature and thickness

Pass `--surface` to bake three channels in the same UV1 atlas. The texture stays linear and switches from BC4 to BC7 for AssetC. The original AO mode remains the default. The following example measures a half-unit neighbourhood and encodes two model units as maximum thickness.

```powershell
sdk/geo_ao/geo_ao.exe assets/models/rock.geo --output assets/models/baked.geo `
    --surface --curvature-radius 0.5 --thickness-distance 2 `
    --asset-root assets --scene assets/levels/cave.scn
```

| Channel | Meaning |
| --- | --- |
| R | Ambient visibility, identical to the AO-only PNG |
| G | Signed local curvature estimate. Byte 128 is flat. Creases are darker and convex edges brighter. |
| B | Estimated thickness divided by `--thickness-distance`, clamped to 1. Thin regions are dark. |

Eight pairs of grazing rays measure normal changes above and below the tangent plane. The result is a scale-dependent edge mask. Set `--curvature-radius` in model units to control the width of the accent. It defaults to one fifth of `--distance`. Keep the radius several texels wide. Five inward rays measure the projected distance to an exit face. The thickness range defaults to `--distance`. An open ray, an entry face or a hit beyond the range counts as fully thick. Use closed meshes with consistent outward normals for the best results. Overlapping shells and disconnected faces can affect both estimates.

OpenPBR reads all channels in the same lookup. Scene updates initialize `uOpenPBRSurface.xy` to 0.35 for curvature contrast and 0.22 for thin surface scattering. Subsequent surface bakes keep custom values. Baking AO alone removes those settings. For manual setup, enable either control in the material's Baked surface group after assigning the packed map. Both controls default to zero for compatibility with single-channel maps. Scattering approximates transmitted directional light on thin non-metals. It does not simulate transport through the volume.

## Choosing settings

Use a power of two from 64 to 4096 for `--size`. Allow more pixels for meshes with many disconnected islands. Increase `--padding` for wider gutters and `--samples` for cleaner cavities. The adaptive sampler may stop before that limit. `--distance` is the maximum AO ray length in local geometry units.

The bake uses only the input mesh in its authored pose. It treats triangles as opaque, including any alpha-cut surfaces. Separate scene objects do not cast into the atlas. Merge static pieces before baking if their contacts matter. Use non-degenerate triangles and leave enough space for all charts in one atlas. Run `geo_ao --help` for the option list.
