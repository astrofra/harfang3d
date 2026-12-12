# Explicit GPU instancing from Lua

## Motivation

In a Windows D3D11 test with 1,200 visible fish, the original scene contributed 1,200 bgfx submissions per frame. Its fixed-step worker simulation completed 13–14 steps per second while the window presented about 60 frames per second. The instancing tutorials use the elapsed frame time for motion so the school keeps its swimming speed as steering updates become less frequent.

The rendering script selects one model display list, supplies its material inputs, owns a persistent matrix buffer and submits a range to a view. This gives applications control over batch membership, upload frequency, visibility and render passes. A scene node can own the simulation state. A plain array of transforms works equally well. The same primitives could later support automatic grouping in the scene renderer or a Studio inspector option.

## Lua contract

| Operation | Result | Behaviour |
| --- | --- | --- |
| `IsInstancingSupported()` | Boolean | Queries the active backend. |
| `PrepareInstancedDraw(model, list, program, values, textures, state)` | Draw, error string | Caches one indexed display list, the graphics program, uniform values, sampler bindings and render state. |
| `CreateInstanceBuffer(capacity, hg.IF_Mat4)` | Buffer, error string | Allocates persistent GPU storage for a positive number of transforms. |
| `UpdateInstanceBuffer(buffer, first, matrices)` | Boolean, error string | Copies a dense Lua array of Harfang matrices or a native `Mat4List` into a contiguous range. |
| `SubmitInstancedDraw(view, draw, buffer, first, count [, group_world])` | Boolean, error string | Binds the range and records one indexed instanced draw for a nonempty range. The group transform defaults to identity. |
| `DestroyInstancedDraw(draw)`, `DestroyInstanceBuffer(buffer)` | — | Release the handle and invalidate its aliases. Repeated destruction is safe. |

An empty diagnostic denotes success. Check the diagnostic from a factory before using the returned userdata. Unavailable instancing, invalid resources, an incompatible program contract, out-of-bounds ranges and drawing uninitialized slots produce diagnostics. A valid zero-length range succeeds without an upload or draw. All native list and range offsets start at zero. Lua matrix arrays start at one. Multiple non-overlapping uploads may arrive in any order.

### Resource ownership

Create and use the resources on the renderer's submitting thread. The draw borrows the model's GPU geometry, the program and the sampled textures. Their owners must keep them alive until the draw is destroyed. Material uniform values and sampler bindings are copied at preparation time. Re-prepare the draw after replacing these resources or changing the material state. A buffer can be shared by multiple prepared draws and views. Each submit resolves the view for the current frame.

Buffer contents persist across frames until overwritten. Uploads are copied to renderer-owned memory before returning to Lua. Finish all writes to a given range before submitting it in a frame. Use distinct slots or buffers when multiple versions must be drawn in the same frame. A submitted draw command lasts one frame. Scripts submit again on each frame even when they reuse every byte in the buffer. Release prepared draws before their borrowed resources. Renderer shutdown also invalidates surviving instancing handles.

### Shader contract

`IF_Mat4` uses four 32-bit float vectors per instance (64 bytes). The vertex shader reads the world matrix columns from `i_data0` through `i_data3` on TEXCOORD7 through TEXCOORD4, and combines them with `mtxFromCols`. These four input semantics are reserved by this layout. A 1,200-fish upload transfers 76,800 bytes. The buffer uses a bgfx dynamic vertex buffer bound with `setInstanceDataBuffer(handle, first, count)`.

The shader applies a vertex-stage `mat4 uInstanceGroup` to the instance transform. Preparation checks this uniform through bgfx shader reflection. The shader author supplies the four instance attributes and their semantics. The group uniform can move an entire batch between submits using local-space instance matrices. Authored mesh transforms still matter. The fish tutorials multiply each simulated root pose by the source mesh transform, which includes rotation and nonuniform scale.

### Views, materials and visibility

The school draws into the opaque view returned by `GetSceneForwardPipelinePassViewId` for the current camera. That view supplies projection, target and depth ordering. The tutorial uses the original fish texture and a small directional-light shader. An application using the full Forward PBR material must supply a compatible instanced shader and the lights, textures and other uniforms required by its chosen pass. Each additional material list, shadow view or depth prepass needs its own appropriate submission. Temporal passes also need previous transforms.

The script owns visibility. It can test bounds for a school and submit a range for each visible school. Fine-grained visibility can be implemented by compacting the visible matrices. The examples keep the complete school in a fixed camera view and submit the full range. The scene holds transform-only simulation nodes. Loading the renderable mesh in a separate source scene prevents a duplicate draw in the ordinary scene traversal.

## Tutorials and acceptance checks

- [Serial instancing](../tutorials/scene_fish_instancing.lua) can draw one range covering the school or submit one range per fish. Both modes use the same poses, mesh, shader, buffer and camera. Pause first and toggle B to isolate submission cost.
- [Worker instancing](../tutorials/scene_fish_instancing_workers.lua) partitions steering into up to eight disjoint ranges. Each job receives a snapshot and returns three acceleration components per fish. The scene thread adopts each complete batch and integrates the current positions and velocities with the measured frame delta. Fish swim at 3 units per second, including while a batch is pending. The renderer uploads once per active frame and reuses the buffer while paused.
- Compare fish submissions separately from total bgfx submissions, which include GUI and view setup. Compare completed simulation steps per second separately from frames presented. Instancing reduces submission overhead. With all 1,200 fish visible the GPU still receives about 2.44 million triangles per opaque pass.
- Verify equal images for one complete range and the equivalent individual ranges, stable rendering across frames without uploads, valid partial writes, diagnostic failures, and cleanup with pending jobs. Runtime coverage is backend-specific.

Run the [GPU readback probe](../harfang/tests/lua_instancing_probe.lua) from a directory containing the Lua module and the compiled tutorial assets.

```text
lua path/to/harfang/tests/lua_instancing_probe.lua resources_compiled
```

In the Windows D3D11 reference run, 160 paused fish produced pixel-identical images for the grouped draw and 160 individual draws. The same test compares an explicit group transform with a partial upload to the final slot. With 1,200 paused fish and the tutorial panel visible, bgfx reported 5 total submissions for the grouped frame and 1,204 for the individual frame. Both runs use the same GPU instance buffer and shader. These counts measure the explicit API; the scene-component renderer has a different CPU submission path.

On macOS 14.1 (Apple M3 Pro), the Metal readback passed the same pixel comparisons, partial upload, and buffer lifetime checks. The serial and worker instancing tutorials also passed the frame-time regression. In the 512-fish benchmark over 40 steps, the serial run and runs with 1, 4, and 8 Lua workers produced the same checksum.

The [frame-time regression](../harfang/tests/lua_fish_frame_time.lua) runs either instancing tutorial with alternating 10 ms and 33 ms frames, a pause and delayed job collection. It checks the distance travelled and the number of GPU uploads. In a separate live run at 1280 × 720 with eight workers, three sampled fish each travelled 3.00 units per real second (rounded) at school sizes of 240, 1,200 and 2,000. Steering completed approximately 60, 26 and 11 times per second respectively.
