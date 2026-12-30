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

## Leap Motion hands (Lua 5.4)

[input_leap_motion.lua](input_leap_motion.lua) draws the wrist and finger joints with spheres and connects them with cylinders. An overhead spotlight casts their shadows on the curved backdrop from the AAA engine scene.

Install the Ultraleap tracking service and [lua-leap-motion](https://github.com/astrofra/lua-leap-motion), then compile the tutorial resources. Run `lua input_leap_motion.lua` from this folder with both `harfang` and `leap` on Lua's module search path. For a macOS build with both projects installed alongside the repository, use the following command.

```sh
LUA_CPATH="../../install/lua/hg_lua/?.so;../../install/lua-leap-motion/?.so;;" \
  ../../install/lua/hg_lua/lua input_leap_motion.lua
```

Place the controller face up and hold both hands 20–30 cm above it. Pinch or close a fist to see the readings change. Move one hand out of view and bring it back. Its colour advances to the next shade while the other hand keeps its colour. **Esc** exits.

![Two tracked hands and their shadows on the studio floor](screenshots/input_leap_motion.png)

## Compare PBR and OpenPBR

After compiling the tutorial resources with a matching HARFANG build, run [`lua scene_openpbr.lua`](scene_openpbr.lua). It opens the [OpenPBR sphere grid](resources/materials/materials_openpbr.scn). Press **Space** to switch to the [original PBR scene](resources/materials/materials.scn) and back. Press **A** to switch between classic forward and AAA with the linear display curve. **Esc** exits.

The [side-by-side captures](../specifications/ROADMAP_OPENPBR_SHADER.md#tutorial-sphere-grid) and [offline comparison page](../specifications/OPENPBR_SPHERE_GRID.html) use the same camera and light for each shader. The menu also compares HARFANG with [native OpenPBR in Cycles and EEVEE](../specifications/ROADMAP_OPENPBR_SHADER.md#blender-reference). Select **Cycles · Direct light** for the controlled test.

## Lua node callbacks

Compile the tutorial resources, then run `lua scene_lua_callbacks.lua` from the tutorials folder with a build that includes scene physics. The [tutorial](scene_lua_callbacks.lua) attaches the same [Lua behaviour](resources/scene_lua_callbacks/cube.lua) to two cubes. They pulse blue while falling and switch to orange on contact with the ground. Press **Space** to change the left cube's pulse rate and **Esc** to exit. The console logs attachment, collision, parameter changes, and cleanup.

In Studio, add `scene_lua_callbacks/cube.lua` to a project and attach it to a node with an object and material. Use the script inspector to edit **Pulse rate** and check compilation. **Project → Run Node Scripts in Editor** enables the blue pulse in the viewport. The tutorial runner supplies the physics update and collision tracking for the orange pulse.

## Fish boids and Lua workers

Compile the tutorial resources and run both examples from the tutorials folder with the Lua runtime built from this branch.

```text
lua scene_fish_boids.lua 240
lua scene_fish_boids_workers.lua 240 4
```

Both use the fish model, texture and scene from *Marine Melodies* and the same [steering function](resources/fish_boids/step.lua). The school combines local separation, alignment and cohesion with individual wander and soft boundary steering. Each fish compares itself with all other fish, so doubling the school size roughly quadruples the work. **Esc** exits and prints the timings.

The [serial version](scene_fish_boids.lua) computes the complete school on the calling thread. The [worker version](scene_fish_boids_workers.lua) gives each job a range of fish and the same snapshot of world positions and velocities. While a batch runs, the main loop keeps rendering the previous complete school. It applies the new transforms in one pass after all ranges are ready. Each range is scoped to the lifetime of its first fish, and completion order has no effect on the merge.

Both examples show a Dear ImGui panel with the rendered step and the time spent capturing, computing or collecting, and applying it. The worker panel also shows how many ranges the render loop has collected for the pending step. **Pause** lets an already submitted batch finish, then **Step** advances exactly one update. **F1** toggles the panel. The worker latency in this panel includes waiting for the render loop's next poll.

Use the same fish count and number of fixed steps to benchmark batch latency without rendering. The harness still creates scene nodes, captures positions from the scene graph and applies the results to the graph. The checksum should match between runs with the same fish count and step count. Batch time includes submission, transfer, computation and result collection. Capture and transform application times are printed separately.

```text
lua scene_fish_boids.lua --benchmark 40 512
lua scene_fish_boids_workers.lua --benchmark 40 512 1
lua scene_fish_boids_workers.lua --benchmark 40 512 4
lua scene_fish_boids_workers.lua --benchmark 40 512 8
```

Windows 11 Release results from an Intel Core i7-10700. Each entry gives mean and p95 batch latency in milliseconds over 40 steps.

| Fish | Serial | 1 worker | 4 workers | 8 workers |
| ---: | ---: | ---: | ---: | ---: |
| 96 | 0.604 / 0.723 | 1.386 / 1.525 | 0.715 / 1.075 | 0.525 / 0.625 |
| 512 | 14.338 / 14.425 | 32.005 / 33.162 | 9.096 / 11.653 | 7.471 / 9.457 |
| 1,200 | 77.448 / 78.954 | 171.671 / 176.980 | 46.382 / 51.522 | 34.529 / 65.997 |

All variants produced the same checksum at each school size. The smallest school stayed near break-even across the parallel configurations. At 1,200 fish, eight workers roughly halved mean batch latency. Graph capture and application still ran on the owning thread and took about 5 ms combined at that size. The table measures a headless fixed-step loop. The interactive worker version delivers results once per rendered frame.

### Explicit GPU instancing

Run the [serial rendering tutorial](scene_fish_instancing.lua) or the [worker rendering tutorial](scene_fish_instancing_workers.lua) with the same compiled resources. Both use the fish texture and a directional-light shader. The panel counts fish draws and matrix uploads.

```text
lua scene_fish_instancing.lua 1200
lua scene_fish_instancing_workers.lua 1200 8
```

Both instancing tutorials advance the fish at 3 scene units per second using the elapsed frame time from `hg.TickClock()`. The serial example computes steering every frame. In the worker example, a completed batch supplies new steering. The scene thread moves the fish and uploads their matrices every active frame, including frames spent waiting for jobs. Press **Space** to freeze the poses and reuse the GPU buffer. In the serial example, press **B** while paused to compare one draw for the school with one draw per fish. Press **Esc** to exit. The [Lua instancing specification](../specifications/SPECS_LUA_EXPLICIT_GPU_INSTANCING.md) covers shader inputs, resource lifetime and range semantics.

### Lua job API

- `hg.LoadLuaJobProgramFromAssets(path)` reads a compiled Lua asset. Check `program:IsValid()` before submission. The asset's chunk returns a function that receives one input value and returns one result value.
- `hg.LuaJobs(worker_count)` creates a queue with a concurrency limit from 1 to 8. The default is 4. The queues share an executor with eight threads. Each queue holds up to 64 outstanding records, including uncollected results.
- `queue:Submit(program, input [, timeout_ms])` returns the handle and a diagnostic string. A rejected request has handle zero. Use `queue:SubmitForNode(node, slot, program, input [, timeout_ms])` to tie the job to a node and its zero-based script slot. Pass `-1` for the node alone. Each owner allows one outstanding job in the queue.
- `queue:Poll(handle)` returns a status, result and diagnostic. The states are `queued`, `running`, `completed`, `failed`, `timeout`, `cancelled` and `invalid`. Polling consumes a terminal result. Use `queue:Cancel(handle)` to request cancellation and `queue:Close()` to cancel outstanding jobs and wait for cleanup. `queue:WaitForResult([timeout_ms])` is useful in headless code. A render loop can poll once per frame.

Inputs and results accept finite numbers, booleans, strings, dense arrays and string-keyed records. Lua strings can contain binary data. Tables transfer by value with a 256 KiB payload cap. Each job opens an independent Lua VM with a restricted set of standard library functions and a default one-second execution timeout. Worker Lua code operates on values from the snapshot. The submitting thread owns live scene reads, changes and result delivery.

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
