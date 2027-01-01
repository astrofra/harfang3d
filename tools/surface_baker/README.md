# surface_baker

`surface_baker` generates, copies or reuses UV coordinates on a HARFANG `.geo` mesh. Bake ambient occlusion on any of its eight channels, optionally packing signed curvature and thickness into the same texture with `--surface`. The tool runs on the CPU and includes its [offline dependencies](vendor/README.md).

## Choose a workflow

These examples assume `surface_baker` is on your path. Start with `surface_baker rock.geo --list-uv` to see which channels contain coordinates and their U and V ranges. Channel numbers are zero-based. `--uv` is short for `--uv-channel`.

| Task | Command | Files written |
| --- | --- | --- |
| Generate UV1 and bake AO (default) | `surface_baker rock.geo --output baked.geo` | `baked.geo`, `baked.ao.png` and metadata |
| Generate only UV3 | `surface_baker rock.geo --uv 3 --uv-only --output atlas.geo` | `atlas.geo` |
| Bake an existing UV3 atlas | `surface_baker atlas.geo --uv 3 --bake-only --surface` | `atlas.ao.png` and metadata |
| Bake AO using the artist's UV0 | `surface_baker rock.geo --uv 0 --bake-only --texture rock.png` | `rock.png` and metadata |
| Copy UV3 to UV1 for OpenPBR and bake | `surface_baker atlas.geo --copy-uv-from 3 --uv 1 --output ready.geo` | `ready.geo`, `ready.ao.png` and metadata |
| Copy UV0 to UV7 without baking | `surface_baker rock.geo --copy-uv-from 0 --uv 7 --uv-only --output copy.geo` | `copy.geo` |

Use `--uv-only` (also spelled `--unwrap-only`) to skip ray tracing and texture output. In `--bake-only` mode the input geometry stays untouched. Omit `--output` and use `--texture` to change the PNG path. This mode is useful for trying different resolutions, sampling settings or output channels without moving a single UV.

### Protecting existing data

* A populated destination channel requires `--replace-uv`, even when writing a new file. Pick the input path as `--output` for an in-place update. Files at the chosen output paths are replaced.
* Generating an atlas triangulates polygons with HARFANG's fan convention so each triangle corner can carry its own coordinates. A direct UV copy preserves the original polygons. Both operations preserve the other UV channels, colors, normals, tangent frames, skinning and material indices. If you replace UV0, check your material textures and regenerate tangent frames for normal mapping as needed.
* For baking, use a single UV tile in [0, 1]. Small border rounding errors up to 0.000001 are tolerated. The tool rejects missing channels, non-finite coordinates, collapsed triangles and triangles outside the tile. With `--skip-invalid-uv`, collapsed and out-of-tile triangles still occlude their neighbours but receive no samples of their own. Copying without baking permits tiled coordinates.
* Keep UV islands separate. The baker warns when triangle interiors overlap at sampled texel centers. A shared texel holds the sample furthest inside a triangle by minimum barycentric weight. The first triangle wins ties. For unique shading on mirrored or stacked islands, generate a fresh atlas on a spare channel.

## Build and test

In a HARFANG checkout with the usual build dependencies and initialized submodules, enable the optional target. For example, on Windows with a Visual Studio generator and a sibling FABGen checkout, run the following from the repository root.

```powershell
cmake -S . -B build -A x64 -DHG_BUILD_SURFACE_BAKER=ON -DHG_BUILD_FBX_CONVERTER=OFF -DHG_FABGEN_PATH=../FABGen
cmake --build build --config Release --target surface_baker
cmake --install build --config Release --component surface_baker --prefix "$PWD/sdk"
python tools/surface_baker/test_surface_baker.py sdk/surface_baker/surface_baker.exe
```

The test uses Python and Pillow. It exercises all eight UV channels, compares combined and separate passes byte for byte, and checks artist UVs, shadow gradients, curvature, thickness, scene bindings and invalid inputs. The baker uses a fixed seed and serial chart packing. OpenMP parallelizes ray tracing when available. Floating point results can vary across platforms and compiler versions.

## Scene updates and shaders

Shaders belong to scene materials. By default, each material keeps its original shader. To change it, supply `--shader` with a relative `.hps` asset path. This sets the program on every material of every matching object in each specified scene. The tool preserves unrelated parameters, textures and render state. It does not convert values between shader models, compile programs or check which assets will be mounted at runtime.

Use `--scene` once per editable JSON scene. The input geometry, any output geometry and the PNG must be under `--asset-root`. Objects referencing the input or output geometry match. Other objects remain untouched. Scenes are rewritten in place. With `--bake-only`, objects keep the original model path. With `--uv-only`, objects reference the output geometry and may switch shaders, without changing any texture bindings.

For example, to bake an existing UV3 atlas and bind it to a custom shader that reads UV3, run

```powershell
sdk/surface_baker/surface_baker.exe assets/models/atlas.geo --bake-only --uv 3 --surface `
    --asset-root assets --scene assets/levels/cave.scn `
    --shader shaders/rock.hps --sampler uBakedSurface --stage 5
```

Omit `--shader` to use the same binding with the original programs. The default sampler is `uAmbientMap`. Custom programs keep the sampler's existing stage or use stage 6 for a new binding. Use `--stage` to select a material slot from 0 to 7. The forward pipeline reserves slots 8 through 15. The shader must read the chosen UV channel, sampler and stage. The stock `core/shader/pbr.hps` and `core/shader/default.hps` have no active ambient-map feature. The tool warns and skips binding on those materials unless you explicitly select a sampler or stage.

Changing the path or slot of an existing binding requires `--replace-texture` (alias `--replace-ambient`). A slot occupied by another sampler is always protected. For older commands, `--replace-uv1` allows replacing both UV1 and its texture binding when writing UV1.

### OpenPBR

The stock OpenPBR shader samples `uAmbientMap` on UV1 at stage 6. If your atlas lives on another channel, copy it to UV1 as shown above or use a custom shader. To generate a fresh UV1 atlas and switch matching objects to OpenPBR, run

```powershell
sdk/surface_baker/surface_baker.exe assets/models/rock.geo --output assets/models/rock_baked.geo `
    --texture assets/models/rock.ao.png --size 512 --padding 4 --samples 64 --distance 10 `
    --asset-root assets --scene assets/levels/cave.scn --shader core/shader/openpbr.hps
assetc assets assets_compiled
```

* AO bakes write a linear PNG with BC4 metadata and mipmaps. For manual setup, assign the PNG to `uAmbientMap` on stage 6.
* The OpenPBR color pass multiplies the linear red channel sampled on UV1 into the existing indirect occlusion. An unbound map costs no extra texture sample. Keep the ORM on UV0. Copy the updated core shaders into the project and recompile them before opening the scene.

## Curvature and thickness

Pass `--surface` to bake three channels in the selected atlas. The texture stays linear and switches from BC4 to BC7 for AssetC. The following example measures a half-unit neighbourhood and encodes two model units as maximum thickness.

```powershell
sdk/surface_baker/surface_baker.exe assets/models/rock.geo --output assets/models/baked.geo `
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

Use a power of two from 64 to 4096 for `--size`. Allow more pixels for meshes with many disconnected islands. Increase `--padding` for wider gutters when generating an atlas. To control how far the texture extends beyond island edges, set `--dilation` from 0 to 64 texels. The default is padding plus two. Use `--dilation 0` for a precise coverage mask. Increase `--samples` for cleaner cavities. The adaptive sampler may stop before that limit. `--distance` is the maximum AO ray length in local geometry units.

The bake uses only the input mesh in its authored pose. It treats triangles as opaque, including any alpha-cut surfaces. Separate scene objects do not cast into the atlas. Merge static pieces before baking if their contacts matter. Use non-degenerate triangles and leave enough space for all charts in one atlas. Run `surface_baker --help` for the option list.
