# Optional Lua adapter for Demo Splat Workspace IPC v1

**Integration specification · Windows x64 · 25 December 2026**

**Decision.** Maintain `dsw.lua` in the Demo Splat Workspace (DSW) repository. It uses the public Lua API of the [standalone shared memory plugin](SPECS_LUA_SHARED_MEMORY.md). The only new native module for the player is the Lua-enabled `shm.dll`. Application logic, including JSON, session IDs, message limits and camera conventions, stays in Lua outside the plugin.

**Compatibility.** Keep IPC v1, the editor, the native SDK and all 28 existing players at the inspected revision unchanged. They retain their statically linked transport. Adding a Lua player requires no rebuild, manifest conversion, Lua installation or plugin deployment for an existing player. Only the new player folder needs the new files.

**Integration milestone.** An unmodified DSW editor launches a small Lua player, connects to it and controls a real HARFANG camera. An operator can explore a scene, record a flight, review it and disconnect. The player runs without the HARFANG source tree, FABGen or a local installation of the original demo. This is a proposed integration. No live connection was tested in the design study.

## 1. Scope and ownership

| Component | Owner | Responsibility |
| --- | --- | --- |
| `shm.dll` | Independent plugin repository | Provide byte regions, mutexes, auto-reset events and process watches through a C ABI and a FABGen Lua binding. |
| Editor process | DSW | Create a session, launch the player, send requests, manage input, record paths and check replies. |
| Existing `dsw_sdk` | DSW | Continue serving the editor and native players. Provide the reference behaviour for compatibility tests. |
| `dsw.lua` | DSW | Implement the player side of IPC v1 in pure Lua. Handle framing, request IDs, synchronization, JSON validation and replies. |
| Lua player and `harfang.dll` | Player author and renderer | Own the scene, clock, window, GPU resources, camera and rendered telemetry. |

The editor remains a separate process. The Lua player calls `require("dsw")`, which loads `require("shm")`. Neither import starts a session or initializes a renderer. The player independently loads `harfang` in the same VM and owns the visible window. The editor sends camera commands without streaming frames back from the GPU.

The editor communicates with one player per session. A native player keeps using the SDK. A Lua player opens the existing named objects using `shm` and follows exactly the same wire contract. Never attach both readers to one slot. Keep `dsw.lua` independent of rendering so a plain Lua interpreter can run protocol tests. The plugin needs no DSW mode, separate application DLL or additional generated binding.

The live fixture needs a minimal Lua player with a DSW manifest and scene catalog. Use an asymmetric static scene with an obvious left/right landmark and at least two camera positions. Keep it independent of Martian Melodies. All integration tests below are separate from the standalone library's release tests.

## 2. Source of truth

Start from these inspected revisions. Record the exact revisions used by the implementation.

| Source | Revision | Relevant files |
| --- | --- | --- |
| HARFANG | `b5b633fc4348fc48c5f9fecc9af8946f7431c3aa` | [Lua target](../languages/hg_lua/CMakeLists.txt), [launcher](../languages/hg_lua/launcher.cpp), [Lua runtime](../extern/lua/CMakeLists.txt), [bindings](../binding/bind_harfang.py) |
| [FABGen](https://github.com/astrofra/FABGen/tree/bbfd5594a238b399068c6344d306e0ffca79116a) | `bbfd5594` | `bind.py`, `lang/lua.py`, `lib/lua/std.py`, `lib/lua/stl.py` |
| [Demo Splat Workspace](https://github.com/astrofra/demo-splat-workspace/tree/dab1d0225b334a1e5251cfa3b8c98eaac94931d5) | `dab1d022` | [IPC v1](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/sdk/protocol-v1.md), [C header](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/sdk/bridge.h), [implementation](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/sdk/bridge.cpp), [adapter](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/sdk/adapter.h) |

The pinned IPC document governs the wire contract. Use `dsw_open`, `dsw_receive`, `dsw_send` and `dsw_close` from the existing SDK in a controller-side test harness. The Lua player needs no SDK linkage. Compare its replies against an unmodified SDK creator.

## 3. DSW shared memory contract

The workspace creates the objects in the current Windows logon session before launching the player. The player receives `--capture-session <sid>` and optionally `--hidden`. A valid session ID contains exactly 32 lowercase hexadecimal characters. Reject invalid or duplicate arguments before opening a mapping. The player always attaches in the non-creator role.

| Property | IPC v1 |
| --- | --- |
| Name | `Local\DSW_<sid>` with one backslash. Companion objects use `_mutex`, `_request` and `_response`. |
| Storage | Paging-file-backed Windows mapping. 64-byte header plus 4,194,304 payload bytes. |
| Framing | One UTF-8 JSON document per message, explicit byte length, no BOM or trailing NUL. |
| Ordering | One outstanding request. IDs start at 1 and increase strictly. The reply echoes the original unsigned 64-bit ID. Preview indices are independent of request IDs. |
| Ownership | The workspace publishes requests. The player validates the pending slot before replying and signals the peer after releasing the mutex. |
| Deadlines | Existing SDK mutex limit 2 s. Controller reply limits 30 s normally, 120 s for `END_JOB`, 1 s for `DETACH`. |

Use `shm.Open("DSW_" .. sid, 4194368, "rw")`. Pass the same logical base name with the appropriate suffix to `shm.OpenMutex` and `shm.OpenEvent`. The plugin adds the `Local\` prefix once. Open existing objects only. Close any partially opened set on error.

The 64-byte header has the little-endian Lua `string.pack` layout `<I4I4I4I4c8I4I4c32`. It holds magic `0x31575344`, version `1`, capacity `4194304`, length, eight raw ID bytes, owner PID, sender and the 32-byte session. The payload starts at offset 64. Use explicit byte lengths and ignore unused bytes. All offsets are zero-based in `shm`.

## 4. Player transport in `dsw.lua`

1. **Attach.** Read and validate the header under `mutex:WithLock(2000, callback)`. Check magic, version, capacity, session and nonzero owner. The first request may already be waiting. Leave the slot and event state intact. Open a process watch with `shm.OpenProcess(owner_pid)` and retain it until close.
2. **Wait.** Call `request:WaitOrExit(owner, timeout_ms)`. An idle timeout keeps the session open. An owner exit or transport failure closes it. The event takes precedence if both are ready. Keep one pending request at a time.
3. **Receive.** Under the mutex, revalidate the header and owner, require sender `1`, validate the nonzero increasing ID and check the length against capacity. Copy exactly the payload into a private binary string. Release the mutex before decoding JSON or calling application code. A zero event timeout still permits up to two seconds of mutex contention.
4. **Reply.** Encode the complete envelope and check its byte length before locking. Revalidate the header and confirm the same sender and ID while locked. Write the payload, length at offset 12, unchanged ID at 16 and sender `2` at 28. Preserve the owner and session. Unlock before calling `response:Signal()`. Consume the pending request exactly once.
5. **Close.** On corrupt framing, failed mapping access, mutex timeout or abandonment, failed signalling or uncertain delivery, invalidate the session and close every handle. Never retry a possibly delivered reply. Explicit close is repeatable and never sends an implicit reply.

Keep the original eight ID bytes private and echo them verbatim. Compare unsigned IDs by decoding two little-endian unsigned 32-bit halves, comparing the high half first and the low half second. Do not convert an ID to a floating-point number or a signed 64-bit quantity. Exercise values above both signed and floating-point precision boundaries.

Check every operation inside `WithLock`. Its success result only confirms callback completion and unlock. Propagate a failed read, write or validation out of the protected callback and close the channel after unlocking. Keep callbacks short and non-yielding. A locally oversized reply detected before any slot write may be replaced by one bounded error envelope.

## 5. Lua contract for the application

The public `dsw.lua` operations below hide the wire layout from player scripts. Validate the installed plugin ABI with `shm.AbiVersion()` before opening any objects. Use ordinary Lua values and keep each session on the render thread. No application type needs registration in FABGen.

| Lua operation | Behaviour |
| --- | --- |
| `dsw.OpenSession(sid, app_id, adapter_version)` | Return an owning session or a clear Lua error. Check the full session string, including any embedded NUL. |
| `session:AddScene(scene_id)` | Register a unique catalog entry before the first poll. Reject empty, duplicate or invalid IDs. |
| `session:SetCapabilities(...)` | Configure preview, camera override, projection override, absolute seeking and dynamic resolution as individual booleans. Freeze the catalog and flags at first poll. |
| `session:Poll(timeout_ms)` | Process at most one incoming request. Return one of the events below. Do not enter an internal blocking service loop. |
| `session:GetPreview()` | Return a read-only snapshot of the pending preview. Include the scene, requested seconds, index, dimensions and native-camera flag. Include position, rotation and horizontal FOV for a camera override. |
| `session:CompletePreview(request, actual_time, pose, lens)` | Validate that the snapshot belongs to this session and its current request. Reply with the effective pose and calibrated lens. |
| `session:Fail(request, message)` | Complete the pending request with one bounded UTF-8 diagnostic. Contain script exceptions in the player loop and route them here. |
| `session:Close()` | Release immediately and idempotently. Garbage collection is a fallback. It must never send a late reply. |

Return snapshots containing numerical values. A pose contains position XYZ and a unit camera-to-world quaternion XYZW. A lens contains the full image dimensions, focal lengths, principal point and viewport. Preserve double precision at the protocol boundary. Retaining a snapshot after close is safe.

Track the current snapshot by object identity in private session state. Keep the original request ID and session generation there. A stale snapshot, a copied table or a request from another session can never authorize a reply.

### Poll events and state transitions

| Event | Adapter action | Player action |
| --- | --- | --- |
| `idle` | No request arrived. No state change. | Pump the window and continue. |
| `handled` | Replied to a handshake or a recoverable protocol error. | Continue without sending a second reply. |
| `preview` | Validated the request and retained its ID bytes. | Render once and call exactly one completion method. |
| `detached` | Successfully acknowledged `DETACH` or `CANCEL_JOB` and closed the transport. | Release graphics resources and exit cleanly. |
| `disconnected` | Transport failed or the peer exited. Invalidate the pending request and close. | Stop rendering, release resources and report the failure once. |

A caller error such as polling before registering a scene, passing a negative timeout, polling while pending, completing twice or using a foreign request raises a Lua error locally. Reject invalid arguments before changing state. On a terminal send failure from a completion method, report disconnection immediately and make further sends impossible. A fresh session requires an explicit open.

## 6. Protocol behaviour and camera fidelity

Follow the pinned IPC document for message fields. Bundle a compatible pure Lua JSON codec and its notices with the adapter. Require explicit empty object and array handling, UTF-8 validation and rejection of non-finite numbers. Keep the codec outside `shm.dll`. The player must run offline without installing Lua packages.

1. Require `HELLO` with protocol version 1 first. Reply with `app_id`, `version`, `sdk` and `adapter` as in the DSW adapter. Answer `LIST_SCENES` with exactly the registered IDs and `GET_CAPABILITIES` with the registered flags.
2. The reference player must demonstrate `preview`, `camera_override` and `projection_override`. Enable `seek_absolute` only with repeatable absolute-time evaluation. Enable `dynamic_resolution` only after a resize test. Keep `offline_job` and `capture_color` false and omit Multi Cam for this milestone. Reject unsupported operations explicitly.
3. Accept `PREVIEW_SAMPLE` with arbitrary nonnegative indices. Validate the scene, finite time, dimensions and either a native camera or a supported pose and lens. The scripted sample `{"native":true}` uses the authored camera. Preserve the requested time independently of the camera index, frame rate and wall clock.
4. A successful response contains `actual_scene_id`, `actual_demo_time_seconds`, `camera_to_world`, `intrinsics` and `viewport`. Preview omits `color`. Populate telemetry from the camera actually submitted. Wrap it in the standard success envelope. For invalid JSON in a valid transport frame, an invalid request or an unsupported operation, send one standard error envelope and remain usable if synchronization is intact.
5. For `DETACH` and `CANCEL_JOB`, return an empty result object before closing. A corrupt transport header, abandoned mutex or peer exit ends the session without further writes.

Run the service on the thread that owns the Lua state and submits HARFANG rendering. Pump events between requests. Poll with a short timeout while idle, initially at most 16 ms, and zero while actively rendering. Keep rendering and user callbacks outside all IPC locks. The controller coalesces unsent previews. Never silently discard a request that has already been received.

### Coordinate conversion

DSW uses a right-handed world, +Y up, camera right +X and forward −Z. HARFANG's camera looks along local +Z. For a common origin and unit scale, use the reflection $S=\mathrm{diag}(1,1,-1)$ consistently for both world and camera coordinates. Map translation by $p_H=S p_D$ and the camera-to-world rotation by $R_H=S R_D S$. Convert via an orthonormal rotation matrix, preserve roll and apply the inverse conversion to reported values. Apply any scene origin or scale once and document it.

Evaluate scene updates first. Apply the camera override before culling and submission. For a centered pinhole with square pixels, viewport width $w$, height $h$ and horizontal field of view $\theta_x$, use

$$
f_x=f_y=\frac{w}{2\tan(\theta_x/2)},\qquad
\theta_y=2\arctan\left(\frac{h}{w}\tan(\theta_x/2)\right).
$$

Use radians in the formula and degrees in DSW's `hfov_degrees`. The principal point is the viewport center in full-image pixel coordinates. Check HARFANG's [projection math](../harfang/foundation/projection.cpp) and [scene pipeline](../harfang/engine/scene_forward_pipeline.cpp) against the effective matrix. The earlier camp test gave approximately 311.769 px at 640 × 360 for a 60° vertical FOV. A nominal field-of-view flag alone is insufficient to establish the projection.

## 7. Build, installation and launch

- Obtain the Lua-enabled build of `shm.dll` for the host’s shared Lua 5.4 runtime and architecture. The generic plugin has its own build and version. The DSW adapter consists of Lua source. Keep both host build systems and existing native player dependencies unchanged.
- Stage `dsw.lua` and its JSON codec on the player’s local `package.path`. Resolve `shm.dll` and the existing `harfang.dll` via `package.cpath` with a single shared `lua54.dll`. Keep `shm.dll` out of the editor and native player directories. Leave global search paths unchanged.
- Place native libraries beside the player executable and compiled resources in the NAC archive. The [launcher](../languages/hg_lua/launcher.cpp) adds the executable directory to the Lua native module search path. Verify the direct Lua entry separately.
- Supply the fixture with an `app.json`, `scenes.json`, a small player script and its compiled assets. Use `lua.exe` as the executable, the player folder as the working directory, and separate launch arguments for the script, `--capture-session` and `{session_id}`. The DSW controller substitutes the session only when the placeholder is a separate argument. Pass `--hidden` through the manifest's hidden arguments. Ensure one player process owns the session and preview window.
- Document installation, runtime dependencies, credits, applicable licenses and how to reproduce the tests. Do not fetch third-party binaries at player startup.

### Launcher compatibility

The related Martian Melodies feasibility study in the workspace under `specifications/martian-melodies/` tested a direct Lua entry and a stock launcher. The direct entry received the dynamic session arguments. The launcher passed its configured arguments to the Lua chunk. Keep direct Lua as the required launch path. A launcher variant may follow once it reliably obtains the per-process ID and hidden flag. Never store a live session ID in `launcher.json` or a shared file.

The compact test layout mounted `demo-assets/camp.nac` with `hg.AddAssetsPackage`. That archive contained 148 compiled resources and occupied about 8.41 MiB. The complete direct Lua probe occupied about 23.86 MiB before the proposed module. Measure the final player again after adding the module.

## 8. Acceptance and handoff for the downstream adapter

Use these tests to accept the integration. Provide commands, tested revisions, results and any deviations in a validation note.

| Gate | Required evidence |
| --- | --- |
| Existing players | Run a previously built native player through handshake, preview and detach without the new files present. Check that the editor and all 28 existing player packages retain their original binaries and dependencies. |
| Wire compatibility | Use the actual DSW SDK as creator and plain Lua as player. Test idle poll, UTF-8, unsigned IDs around 2^53 and 2^63 up to 2^64 − 1, exact 4 MiB payloads, oversized local replies, stale IDs, duplicate replies, invalid frames and peer exit. Test size limits independently of JSON validation. |
| Lua lifetime | Load `harfang` and `dsw` in either order and pre-load `shm` independently. Exercise repeated imports, ABI mismatch, malformed IDs, partial attach, repeated close, garbage collection, reconnection, old snapshots, a Lua error during a pending preview and forced disconnect. Check for handle leaks. |
| Real editor | Connect from an unmodified workspace. Verify the scene list and flags. Test scripted view, Free Camera, Record, Space start/stop, review, path replay and Disconnect. Recording and path storage remain editor responsibilities. |
| Effective camera | Render A → B → A with a fixed clock. Both A frames must match and B must differ. Check the asymmetric landmark against an independent projection, including roll and two aspect ratios. Pass [the workspace flight checks](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/src/flight.cpp). |
| Isolation and shutdown | Run two players concurrently with different IDs. Each responds to its own controller. Test visible and hidden windows, controller termination, player exit, a pending request and normal detach. The controller must never wait for an orphaned window. |
| Responsiveness | Record median and 95th-percentile round-trip times for at least 300 warmed-up preview requests at 640 × 360. Report cold startup separately. Compare against a native DSW player on the same host. Check that the preview remains responsive while idle and during continuous mouse input. |
| Distribution | Run a relocated package from a path containing spaces and non-ASCII characters, with no development checkout on the search path. Load a compressed NAC without an unpacked asset tree and verify all native dependencies. |

Provide `dsw.lua`, the codec and notices, plugin version, packaging instructions, player fixture, SDK controller test harness, automated test results and a short operator guide. Report each capability as tested, deferred or unsupported. A working module import alone does not demonstrate a live connection.

## 9. Future capture extension

Keep the command slot unchanged. At 1920 × 1080 an RGBA8 image and float32 depth already require about 15.82 MiB. In the proposed architecture the renderer and the native COLMAP writer share the same process, so they can exchange owned buffers locally. A second mapping is only worth evaluating if a separate process has a demonstrated need for bulk data.

A later capture milestone should cover the following items.

- Add `BEGIN_JOB`, ordered `CAPTURE_SAMPLE`, `END_JOB` and job cleanup on cancellation under the existing protocol. Reject mismatches against the frozen job. Acknowledge a sample only after readback and file completion. Advertise capture flags only after successful end-to-end verification.
- Define image descriptors with explicit dimensions, format, row stride, orientation and lifetime. Start with a checked native copy from a completed readback. The inspected HARFANG binding exposes `Picture:GetData` as a process-local address. It carries no size or lifetime information. Keep the picture alive throughout the copy. Never put pointers in messages, jobs or recordings.
- Convert RGBA to RGB and reconstruct positive axial depth from the effective projection. Mark the sky and invalid samples with zero depth. Preserve the surface beneath transparent contact shadows. Freeze scene time and shader clocks. Validate reprojection and shared tracks against [the DSW capture verifier](https://github.com/astrofra/demo-splat-workspace/blob/dab1d0225b334a1e5251cfa3b8c98eaac94931d5/tests/verify_capture.py).
