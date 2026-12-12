# HARFANG® Tutorials

These **tutorials** demonstrate the usage of the HARFANG API in **Python**, **Lua**, **Squirrel** and **native JavaScript (QuickJS)**.

For the thirty-two native JavaScript ports, launch commands and validation, see
[the JavaScript tutorial guide](README_JS.md).

For the single-file Lua Gaussian tutorial with preloaded Houseplant/Saari models and an ImGui selector, see
[Gaussian splatting](GAUSSIAN_SPLATTING.md).
For Gaussian node components mixed with opaque meshes, shared assets, culling and point preview, see
[Gaussian splats in the scene graph](GAUSSIAN_SPLATTING_SCENE.md).

Shared rendering resources are maintained in [core-package](../core-package/README.md). The bundled `resources/core` directory is its synchronized copy; use `cmake -P tools/sync_core_package.cmake` from the repository root to check parity.

To run the tutorials:

1. Download or clone this repository to your computer _(eg. in `d:/tutorials-hg2`)_.
2. Download _assetc_ for your platform from [here](https://harfang3d.com/releases) to compile the tutorial resources.
3. Drag and drop the tutorial resources folder on the assetc executable **-OR-** execute assetc passing it the path to the tutorial resources folder _(eg. `assetc d:/tutorials-hg2/resources`)_.

![assetc drag & drop](https://github.com/harfang3d/image-storage/raw/main/tutorials/assetc.gif)

After the compilation process finishes, you will see a `resources_compiled` folder next to the tutorials resources folder.

You can now execute the tutorials from the folder you unzipped them to.

```bash
D:\tutorials-hg2>python draw_lines.py
```
or
```bash
D:\tutorials-hg2>lua draw_lines.lua
```
or
```bash
D:\tutorials-hg2>hg_squirrel draw_lines.nut
```

Recent builds of this fork do not guarantee working Python artifacts on every platform/configuration. If Python is unavailable in your build, prefer the Lua or Squirrel tutorial entry points.

Alternatively, you can open the tutorial folder using [Visual Studio Code](https://code.visualstudio.com/) and use the provided debug targets to run the tutorials.

**If you want to know more about HARFANG**, please visit the [official website](https://www.harfang3d.com).

## Lua node callbacks

Compile the tutorial resources, then run `lua scene_lua_callbacks.lua` from the tutorials folder with a build that includes scene physics. The [tutorial](scene_lua_callbacks.lua) attaches the same [Lua behaviour](resources/scene_lua_callbacks/cube.lua) to two cubes. They pulse blue while falling and switch to orange on contact with the ground. Press **Space** to change the left cube's pulse rate and **Esc** to exit. The console logs attachment, collision, parameter changes, and cleanup.

In Studio, add `scene_lua_callbacks/cube.lua` to a project and attach it to a node with an object and material. Use **Scene → Prepare Play in VS Code…** and set a breakpoint inside `OnUpdate`. The current Studio scene player runs the blue pulse. The tutorial runner supplies the physics update and collision tracking for the orange pulse.

## Screenshots
* Model Builder Iso Surface
![Model Builder Iso Surface](screenshots/model_builder_iso_surface.jpg)

* Model Builder
![Model Builder](screenshots/model_builder.jpg)

* AAA Rendering Pipeline
![AAA rendering pipeline](screenshots/aaa.png)

* Mouse flight controller
![Mouse flight controller](screenshots/game_mouse_flight.png)

* PBR materials
![PBR materials](screenshots/scene_pbr.png)

* Draw to multiple viewports
![Physics pool](screenshots/scene_draw_to_multiple_viewports.png)

* Physics pool of objects
![Physics pool](screenshots/physics_pool_of_objects.png)

* Physics Kapla
![Physics Kapla](screenshots/physics_kapla.png)

* Scene Instances
![Scene Instances](screenshots/scene_instances.png)

* Scene with many nodes
![Many object nodes](screenshots/scene_many_nodes.png)

* Forward rendering pipeline, using the lights priority
![Lights priority](screenshots/scene_light_priority.png)

* Dear ImGui edition
![Dear ImGui edition](screenshots/imgui_edit.png)

## Gaussian splatting (Lua, native API)

See [the Gaussian splatting tutorial](GAUSSIAN_SPLATTING.md) for the single-file Houseplant/Saari application, ImGui model selector, native trackball and RGB axis gizmo. Conversion and rendering are native; assetc reads `.meta` settings and invokes toolchain `gsplatc`. The unified tutorial is validated on Windows/D3D11.

The companion [scene graph tutorial](GAUSSIAN_SPLATTING_SCENE.md) demonstrates `GaussianSplat` components through `SubmitSceneToPipeline`, including multiple instances, parent transforms, opaque depth, bounding-box culling and explicit point preview. Both tutorials ship in `gsplat_tutorial_package`.
