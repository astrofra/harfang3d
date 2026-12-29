# Gaussian splats in the scene graph

To inspect a single plant in Studio, open [gaussian_splatting/gsplat0.scn](resources/gaussian_splatting/gsplat0.scn) in the tutorial project. The model path `gaussian_splatting/source/plant.hgs` is relative to the asset root. The [binary SPLAT source](resources/gaussian_splatting/ATTRIBUTION.md) uses −Y up, so the node rotates 180° around X. Leave the import pre-rotation at zero. The [PLY axis conversion](../specifications/SPECS_GAUSSIAN_SPLATTING_HGS2.md#gaussian-ply-coordinates) applies only to PLY data.

[gaussian_splatting_scene.lua](gaussian_splatting_scene.lua) demonstrates the `GaussianSplat` node component in the **classic forward pipeline**. Three Houseplant nodes share one cached asset. Two start in view, alongside an opaque floor and moving blue cube; the third starts far outside the camera frustum. An ImGui panel controls their common parent, separation, opacity, culling and explicit point preview.

The cube moves between the plants with `x = separation * sin(phase)` and `z = 0.8 * cos(phase)`. This path crosses both plant volumes, alternating in front and behind them over a roughly nine-second cycle. It follows the same parent transform as the plants. Pause its motion to inspect the opaque mesh/Gaussian depth interaction at a particular position.

Native depth testing uses Gaussian-center depth. Crossing the cloud exposes this approximation: the intersection can have soft or imperfect boundaries instead of a precise mesh-like cut.

A warm point light follows the cube, while a cool point light stays near the right plant. Gaussians use the enabled point light with the highest numerical priority; **Switch main point light** swaps their priorities. Scene fog also affects the Gaussians. **GS fog** allows fog comparisons. Lighting is enabled by `HG_GSPLAT_POINT_LIGHT` in `core/gaussian_splatting/environment.sh`; change the define and recompile assets to exclude it. Scene lights control diffuse intensity directly. The contribution adds to captured appearance, without normals, shadows or specular response.

For standalone rendering, Houseplant/Saari switching and spherical harmonics, keep using [gaussian_splatting.lua](GAUSSIAN_SPLATTING.md). Both examples reuse the existing C++ renderer. The scene tutorial needs the scene-component bindings introduced on `gsplat-editor`.

## Build and run

From the repository root, with the Lua build configured:

```sh
cmake --build ../build/lua-cmake --config Release --target gsplat_tutorial_package --parallel 8
../build/lua-cmake/gaussian_splatting/Release/app/run_scene.command
```

The shared package contains both Lua entry points, the installed runtime and compiled Gaussian, ImGui and default forward material shaders. `run.command` still launches the standalone tutorial. On Windows/D3D11 use `run_scene.bat` or `run.bat` in the corresponding package. `gsplat_scene_tutorial_run` builds and launches the scene example directly.

Alternatively, compile all tutorial resources with `assetc` and run from `tutorials/`, supplying the native module path through your launcher:

```sh
assetc -api MTL -platform osx resources resources_compiled
lua gaussian_splatting_scene.lua
```

Use `-api DX11 -platform windows` on Windows. The application mounts only `resources_compiled`; it never loads source `.splat`/`.spz` files. Houseplant is required by this example; the shared package also includes Saari for the standalone example. The movable `app/` directory needs no Python runtime or developer library paths. `manifest.json` hashes both Lua sources, compiled resources and installed binaries.

## Component and rendering API

Create the asset once in `PipelineResources`, then reference it from as many node components as needed:

```lua
hg.AddAssetsFolder("resources_compiled")
local resources = hg.PipelineResources()
local scene = hg.Scene()
local asset = hg.LoadGaussianSplatAssetFromAssets("gaussian_splatting/source/plant.hgs", resources)

local node = scene:CreateNode("Plant")
node:SetTransform(scene:CreateTransform(hg.Vec3(0, 0, 0), hg.Vec3(math.pi, 0, 0)))
node:SetGaussianSplat(scene:CreateGaussianSplat(asset))
node:GetGaussianSplat():SetOpacity(0.8)
-- node:GetTransform():SetParent(parent_node) applies the parent transform too.
```

Houseplant's source is -Y up, so each plant receives a 180-degree X rotation. **Lua transform angles are radians**: use `math.pi`, or `hg.Deg(180)`. Serialized scene JSON uses degrees. Native Gaussian rendering supports positive, uniform world scale; nonuniform or mirrored transforms are unsupported.

Keep one context per camera/rendering consumer and pass it to the forward submission each frame:

```lua
local pipeline = hg.CreateForwardPipeline()
local context = hg.CreateSceneGaussianSplatRenderContextFromAssets("core/gaussian_splatting")

-- Each frame, after changing transforms:
scene:Update(dt)
local next_view, passes = hg.SubmitSceneToPipeline(0, scene, viewport, view_state,
    pipeline, resources, context)
hg.ImGuiEndFrame(next_view)
hg.Frame()

-- Before RenderShutdown:
hg.DestroySceneGaussianSplatRenderContext(context)
resources:DestroyAll()
hg.DestroyForwardPipeline(pipeline)
```

C++ gathers enabled components, applies their world transforms, culls entire clouds and submits all retained instances to a **common depth sort**. The Gaussian stage follows opaque meshes and precedes transparent meshes. It preserves color and opaque depth. The returned view ID is the first free view, suitable for ImGui; the submission does not call `Frame()` itself. Shared assets avoid duplicate model storage, but each retained instance contributes its full count to the rendering budget and sort workload.

`context.scene_fog` and `context.scene_point_light` default to `true`; `context.point_light_strength` defaults to `1`. Fog reads `scene.environment.fog_near`, `fog_far` and `fog_color`, with the same linear view-depth ramp as forward materials. Equal near/far values disable it. Point-light selection considers all enabled point lights, including ones outside the regular forward light slots. Equal priorities choose the lowest node index. `context.main_point_light_name` reports the last selection. Fog and lighting run at draw time and leave the Gaussian projection/sort cache reusable when only these parameters change. See the [Gaussian Splatting manual](../doc/doc/man.GaussianSplatting.md) for formulas and limitations.

## Controls and statistics

| Control | Effect |
|---|---|
| Display | Explicitly select native Gaussians or opaque points for debugging |
| GS fog | Enable scene fog on Gaussians |
| Switch main point light | Choose the moving warm or stationary cool light by changing priority |
| Bounding-box culling | Toggle conservative per-node frustum rejection |
| Opaque occluder | Hide/show the blue mesh to inspect depth occlusion |
| Animate occluder | Pause/resume the cube's sinusoidal movement through both plants |
| Right plant enabled / Right opacity | Change the component independently of the shared asset |
| Parent yaw | Rotate all three plant nodes and the cube through their parent transform |
| Half separation | Move the two visible plants apart or overlap them |
| Points per asset / Apply point budget | Select and apply the preview simplification budget |
| Point radius | Set the billboard radius in framebuffer pixels |
| Left drag / wheel / right or middle drag | Orbit / dolly / pan outside ImGui |
| Reset camera / R / Escape | Restore the camera / restore outside ImGui / quit |

At the initial pose, culling reports **3 candidates, 2 retained, 1 culled**, with **227,296 retained source splats**. Disabling culling retains all three instances (340,944 splats) without changing the visible plants. A disabled component, disabled node or zero-opacity component is excluded before the candidate count. Statistics shown in the panel describe the preceding submission.

The point preview uses the existing pinned meshoptimizer position-only simplifier and static colored billboards. The budget is an upper target per shared asset; the actual result may contain fewer points. Geometry is generated on first use and regenerated when **Apply point budget** changes the budget. Changing the slider alone does not rebuild it. This CPU operation can cause a pause with large assets.

Points show DC color with circular cutouts and depth writes. They do not reproduce Gaussian covariance, higher SH or translucent blending; opacity controls a cutout threshold. This is an explicit debugging choice, never an automatic fallback. `context.retained_splats` still counts source splats, while `context.result.count` reports submitted splats or preview points according to the active mode.

Native rendering requires a supported compute backend and a perspective view. The engine and Studio also support Gaussian components in AAA; the [manual](../doc/doc/man.GaussianSplatting.md) shows that overload and its temporal/attribute-buffer limits. This example uses classic Forward and does not exercise AAA, transparent-mesh/Gaussian interleaving, shadows or native Gaussian LOD. See the [implementation report](../specifications/GSPLAT_EDITOR_IMPLEMENTATION.md) for the renderer's limits.

## Validation

In an interactive graphics session:

```sh
cmake --build ../build/lua-cmake --config Release --target gsplat_scene_tutorial_smoke
```

Validated on macOS/arm64 with Metal, including Retina rendering and a relocated package whose path contains spaces. The Windows/D3D11 launch path is provided but has not been run for this new scene example.

The runner executes the actual Lua entry point for 184 frames with a fixed time step. It exercises shared asset references, parent transforms, culling, opacity/enabled changes, fog toggles, point-light priority changes, both display modes, deferred preview-budget application, resizing, framebuffer/input scaling and cleanup. It checks that the cube crosses both plants and travels in front and behind them, and that pausing holds its phase. Captures check visible plant/mesh pixels, identical foreground pixels with culling on/off while paused, and newly revealed plant pixels when the occluder is hidden. Images and logs stay in the build tree. `gsplat_tutorial_smoke` continues to validate the original Houseplant/Saari tutorial separately.

Houseplant attribution and source checksums are recorded in [ATTRIBUTION.md](resources/gaussian_splatting/ATTRIBUTION.md).
