# Gaussian scene fog and main point-light prototype

**Current implementation:** see the [Gaussian Splatting manual](../doc/doc/man.GaussianSplatting.md).
Forward AAA is now supported; Studio lighting enable/gain controls have been replaced by
a shader compile-time switch and ordinary scene light intensity. The report below records
the earlier implementation stage.


Implemented on `gsplat-editor`, 2026-12-07. This extends the [scene integration](GSPLAT_EDITOR_IMPLEMENTATION.md) in classic forward rendering. AAA remains outside this prototype.

## Result

Gaussian components now use the scene fog and the enabled point light with the highest numerical priority. Both effects follow scene edits and animated light transforms. They work with multiple globally sorted Gaussian instances and with the explicit point preview. The existing Gaussian stage remains between opaque and transparent meshes; these effects add no Gaussian pass, compute dispatch, texture or per-splat storage.

Studio's **GSplat** viewport menu exposes **Scene fog**, **Main point light (prototype)**, **Point-light strength**, and the selected light's name. The switches and strength are viewport preferences stored in `.editor`; the fog and light parameters remain ordinary scene data. The [Lua scene tutorial](../tutorials/GAUSSIAN_SPLATTING_SCENE.md) adds a warm light following the moving cube and a cool competitor. A button changes their priorities.

## Fog and compositing

For each Gaussian center, using its view-space depth `z`:

```text
fog = clamp((z - fog_near) / (fog_far - fog_near), 0, 1)
output_rgb = mix(lit_rgb, scene_fog_rgb, fog)
```

This is the classic forward fog convention. Equal planes disable fog; a reversed interval produces the same reversed ramp as forward materials. Fog runs after lighting and before the existing premultiplied-alpha output. Neither effect changes opacity, support, ordering or depth. A translucent Gaussian therefore contributes fog color in proportion to its alpha instead of painting an opaque fog rectangle. Opaque geometry continues to reject covered splats through the existing depth test.

Fog is evaluated at the Gaussian center, not integrated through its volume. Large splats retain a constant fog factor across their footprint. This follows the renderer's existing center-depth approximation. The point preview retains circular cutouts and depth writes; it does not gain native Gaussian transparency.

## Main point-light selection and response

Selection scans all scene light nodes, independently of the limited forward light slots:

1. Keep enabled nodes with a point-light component and finite priority. Ignore directional and spot lights.
2. Select the greatest priority. Resolve ties by the lowest node index for deterministic behavior.
3. Use the node's world position, including parents, and its radius, diffuse color and diffuse intensity.

Selection is global for a submission, not the nearest light per cloud. An out-of-range high-priority light still wins; a lower-priority light is not substituted. No eligible light means no added contribution. Enabled-state rules match the engine's existing `Node::IsEnabled()` behavior.

Splats contain captured radiance and directional SH appearance, not an albedo/normal/roughness material. The prototype deliberately uses an isotropic gain:

```text
attenuation = max(1 - distance(splat_center, light_position) / radius, 0)
light_rgb = max(diffuse_rgb * diffuse_intensity * point_light_strength, 0)
lit_rgb = captured_rgb + captured_rgb * light_rgb * attenuation
```

Radius zero means unlimited range, matching the forward attenuation convention. A negative/nonfinite active radius is rejected. Strength defaults to one; zero disables the contribution. Scene integration rejects negative/nonfinite strength. Color operates in the Gaussian renderer's existing RGB domain; this introduces no new color-space conversion or exposure model.

This can demonstrate a moving colored light interacting with the clouds while preserving the original appearance when disabled. It is not physical relighting: it cannot remove baked shadows, recover albedo or illuminate black captured pixels. There are no normal-dependent diffuse lobes, specular highlights, cast/received shadows or occlusion between a light and a splat. Bright sources can saturate an LDR target. Covariance-derived normals and a calibrated material model would need a separate investigation.

## Implementation and API

The projection shader stores center view depth in the previously unused `basis.w` channel. The native vertex shader reconstructs the center from its cached NDC position, depth and projection parameters, including off-axis offsets. Light position is transformed into view space on the CPU; rigid views preserve attenuation distance. The point-preview vertex shader uses its ordinary model-view transform. Both shaders share `environment.sh`.

Environment uniforms are supplied at draw time. They are intentionally absent from the projection/sort cache key. Changing fog, light color, priority, intensity, radius, position or prototype strength does not invalidate cached Gaussian data. Moving the camera or a Gaussian node still invalidates the appropriate cached data as before. Disabled uniforms are explicitly reset on every draw.

`SceneGaussianSplatRenderContext` adds:

| Field | Default | Purpose |
|---|---|---|
| `scene_fog` | `true` | Read fog from `Scene::environment` |
| `scene_point_light` | `true` | Select the main point light from the scene |
| `point_light_strength` | `1` | Additional contribution multiplier; Studio exposes 0–2 |
| `main_point_light_name` | empty | Last selected eligible light; empty if selection is disabled or absent |

These fields are available in C++ and the generated bindings. Scene submission constructs its own environment from the scene and context controls. It overrides `context.settings.environment` for that submission.

Standalone `SubmitGaussianSplats` instead accepts `GaussianSplatRenderSettings::environment`, a `GaussianSplatEnvironment` containing fog planes/color and point-light enabled flag, world position, radius and intensity-weighted diffuse color. Its defaults disable both effects, preserving existing standalone applications. For example, in Lua:

```lua
local settings = hg.GaussianSplatRenderSettings()
local environment = hg.GaussianSplatEnvironment()
environment.fog_near, environment.fog_far = 3.5, 9
environment.fog_color = hg.Color(0.15, 0.2, 0.25)
environment.point_light_enabled = true
environment.point_light_position = hg.Vec3(0, 1, -1)
environment.point_light_radius = 2.5
environment.point_light_diffuse = hg.Color(0.75, 0.2625, 0.06)
settings.environment = environment -- value assignment
-- Pass settings to the existing SubmitGaussianSplats call.
```

Active nonfinite fog/light inputs fail before Gaussian GPU commands are submitted. Errors are returned through the existing submit result. Scene forward mesh commands may already have been queued before a Gaussian validation failure.

No HGS, component, scene binary or metadata format change is required. Existing projects must update and recompile the **complete** `core/gaussian_splatting` package, including `project.sc`, native/points vertex shaders and the new include. Old compute shaders do not provide the depth channel needed by the new effects. The canonical package and tutorial mirror are synchronized; Studio new-project templates include them.

## Validation and limits

Validated on macOS ARM64 / Metal:

- Engine, generated Lua bindings and Studio build; updated shaders compile through AssetC.
- The existing scene GPU probe checks shared assets, global sorting, culling, hierarchy, component opacity and mesh depth.
- The environment GPU probe performs 41 full-image comparisons covering both native Gaussians and debug points: light priority changes/ties/disabled lights, selection despite full forward spot slots, attenuation, intensity/strength, unlimited radius, fog ramps/toggles, combined effects and unchanged alpha. It also checks off-axis perspective, transformed cameras, orthographic points, invalid inputs and opaque mesh depth.
- Environment-only changes assert zero projection/sort dispatches after the first native submission. This is a cache-behavior check, not a GPU timing benchmark.
- The actual scene tutorial smoke test covers 184 frames, effect controls, priority changes, cube animation, culling comparisons, native/points, resizing and shutdown.
- A packaged Studio project loads the clouds, fog and point lights, compiles its assets, renders a viewport capture and exits cleanly. The GSplat menu was visually checked; toggles, selected light and a saved nondefault strength round-trip through `.editor` using File / Save.

Run the numerical GPU checks from the engine repository root:

```sh
python3 harfang/tests/run_gaussian_scene_probe.py \
  --gsplatc ../build/lua-cmake/tools/gsplatc/gsplatc \
  --lua ../build/lua-cmake/extern/lua/lua \
  --module ../build/lua-cmake/languages/hg_lua \
  --assets ../build/lua-cmake/gaussian_splatting/Release/app/resources_compiled \
  --output ../build/gsplat-environment-tests/effects
cmake --build ../build/lua-cmake --target gsplat_scene_tutorial_smoke
```

Local logs, captures and the packaged application are under `../build/gsplat-environment-tests/`; tutorial captures are under `../build/lua-cmake/gaussian_splatting/Release/`. Generated files are not committed. Windows/D3D11 execution remains unverified for this change. Native orthographic rendering, AAA, arbitrary interleaving with transparent meshes and physical relighting are outside this delivery.
