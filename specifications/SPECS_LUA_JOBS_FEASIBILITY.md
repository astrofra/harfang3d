# Multithreaded Lua jobs in Harfang

Feasibility study, 12 December 2026.

The initial Harfang implementation exposes a shared executor and one-shot Lua queues with explicit polling, cancellation and node or script-slot ownership. The fish tutorials exercise a fixed-step snapshot and result merge through the real scene graph. The optional Studio attachment and worker debugger remain proposals. [Running the fish tutorials and Lua job API](../tutorials/README.md#fish-boids-and-lua-workers)

## Recommendation

Add a runtime service for asynchronous Lua computations. Run each active job in an independent Lua VM and cap concurrency at **eight jobs across the player**. A job can belong to a node attachment or to the application. In both cases, the submitting thread copies the input and receives the result. A node behaviour can then apply the result to the scene during a regular update.

Start with one-shot, data-only jobs and an ordinary node script as the optional controller. This covers workloads such as scoring path candidates, generating terrain samples, and processing procedural data. A controller can keep using its existing callbacks and public parameters. Recurring work can gain persistent Lua sessions once measurements show that VM startup materially affects it. [Harfang Task Scheduler Specification](SPECS_HARFANG_TASK_SCHEDULER.md)

## What exists today

| Area | Finding | Implication |
| --- | --- | --- |
| Native scheduler | The repository has a specification for a reusable CPU scheduler and an independent Lua adapter. The proposed `TaskScheduler` and `LuaTaskService` are absent from the current engine sources. The foundation thread API exposes naming, priorities and CPU counts. | Implement the scheduler as a foundation facility and the Lua adapter on top. The first job slice needs a fixed pool, a bounded queue, cancellation and completion delivery. [Scheduler design](SPECS_HARFANG_TASK_SCHEDULER.md), [foundation thread API](../harfang/foundation/thread.h) |
| Scene Lua VM | One `SceneLuaVM` owns the Lua state, the shared `G` environment and the complete `hg` bindings. Each Script component gets an environment in that state. Scene systems invoke callbacks serially and pass live engine objects. `LuaObject` copies and destruction touch the originating VM registry. | Keep scene callbacks on the scene-owning thread. Move values across the boundary through an owned data representation. [Scene VM](../harfang/engine/scene_lua_vm.cpp#L399), [scene systems](../harfang/engine/scene_systems.cpp#L140), [Lua object operations](../harfang/script/lua_vm.cpp#L24) |
| Lua 5.4 | Separate states have independent interpreter state. Lua coroutines share the parent state's global environment, and `lua_xmove` transfers values within that state. | Create each job VM with `lua_newstate` or `luaL_newstate`. Coroutines are useful for cooperative sequencing inside one VM. [Lua state creation](https://www.lua.org/manual/5.4/manual.html#lua_newstate), [Lua threads](https://www.lua.org/manual/5.4/manual.html#lua_newthread), [Lua stack transfers](https://www.lua.org/manual/5.4/manual.html#lua_xmove) |
| Studio and Play | The inspector already resolves Lua sources and runs Luac checks on a Studio background channel. Prepare Play builds an asset snapshot and generates a VS Code workspace. The player runs scene callbacks in a native loop and attaches Lua Debug to the scene VM. | Reuse the authoring and cooking pipeline. Put the runtime job service in the player and expose it to other applications through the engine API. [Studio inspector specification](SPECS_STUDIO_LUA_SCRIPT_INSPECTOR.md), [player workflow](SPECS_STUDIO_LUA_CALLBACKS_VSCODE_FEASIBILITY.md#vs-code-debugger-feasibility) |

Parallel scene callbacks would require ownership rules across the binding surface, scene structures, physics and renderer-facing resources. A mutex around the existing VM serializes Lua execution. Separate workers with copied inputs make the work eligible for parallel execution while keeping scene mutation inside an existing owner-thread boundary.

## Execution contract

### Concurrency and queue limits

- Interpret **eight jobs max** as eight simultaneous worker invocations. Count running jobs across all nodes, instances and standalone callers in a player. A job keeps its execution slot until its Lua call and cleanup have finished, including after a cancellation request.
- Use one runtime-owned service backed by long-lived CPU threads. A pool of four on a desktop with sufficient CPU capacity is a reasonable starting configuration for profiling. Allow the application to set a lower value or opt in to eight. Use one worker for serial comparisons. An explicit synchronous test or debug mode can run one invocation at a time on the owning thread with the same data contract.
- Bound accepted outstanding jobs separately, including queued jobs and completed results that have yet to be collected. The prototype can start with **64 outstanding records**, **256 KiB per input or result** and a separate aggregate memory budget. At capacity, submission returns a busy status immediately. A strict eight-outstanding policy can use the same service with an outstanding limit of eight. Capacity and payload limits are starting values to measure.
- Each recurring node job slot keeps at most one outstanding invocation. If a newer update arrives while that slot is busy, the controller can retain a dirty flag and capture the latest inputs when it has capacity again. This bounds queue growth when many copies of a scene request work every frame. Explicit one-shot submissions keep their own handles and receive an explicit acceptance or busy result.

### Worker VM and data

- Load a named project Lua asset on the owning thread and capture immutable program bytes for each submitted revision. A worker initializes a fresh VM on its thread, loads a chunk that returns a function, calls it with an owned input value, copies out its result and closes the VM on the same thread. A job has one entry and one terminal result. Compiled bytes are shareable, and mutable module globals and upvalues belong to a single VM. Retain the source path and revision with each job for diagnostics.
- Use the proposed `TaskValue` contract for transfer. Support booleans, integers, finite numbers, strings, byte buffers, arrays and string-keyed records. Enforce limits on size, depth and element count while copying. Use raw table traversal and report unsupported values, metatables, cycles and aliasing at submission or result conversion. Each receiving VM gets its own tables. Use an owned byte representation for dense arrays only after profiling shows that table conversion dominates.
- Start with a worker-specific Lua profile containing selected base functions, math, strings and tables. Construct the profile explicitly because `NewLuaVM` opens all standard libraries. Keep the full `hg` namespace, scene handles, asset mounts, native module loading and file or device operations on the owning side. Start with self-contained worker assets. Pure Lua dependencies can follow through a project module list resolved to immutable bytes before dispatch. [Current VM bootstrap](../harfang/script/lua_vm.cpp#L443), [scheduler value and module contracts](SPECS_HARFANG_TASK_SCHEDULER.md#data-boundary)
- Allocate a per-VM heap budget through Lua's allocator interface, separate from the transport budget. Protect VM initialization, input conversion, chunk execution and the entry call so exhaustion becomes a bounded failure result. Use a host-owned deadline and cancellation token checked by an instruction-count hook before either chunk initialization or invocation can run Lua instructions. The current Harfang watchdog updates its timestamp after every successful ping, so it measures the interval between pings. A job deadline needs a fixed start time and a distinct timeout result. Keep the initial worker profile free of nested protected calls and coroutines that could intercept the host's termination signal. Native functions on workers require an audit for bounded execution so shutdown can rely on cooperative cancellation. [Existing watchdog](../harfang/script/lua_vm.cpp#L89), [Lua allocator](https://www.lua.org/manual/5.4/manual.html#lua_newstate), [Lua hook API](https://www.lua.org/manual/5.4/manual.html#lua_sethook)

For example, the following worker asset can be submitted by a terrain node or by a standalone generation tool.

```lua
return function(input)
	local heights = {}
	for i, x in ipairs(input.samples) do
		heights[i] = input.amplitude * math.sin(x * input.frequency)
	end
	return heights
end
```

### Completion and scene updates

```mermaid
flowchart LR
    A["Application or node callback"] --> B["Copy inputs and enqueue"]
    B --> C["Independent Lua VM on a worker"]
    C --> D["Publish result or diagnostic"]
    D --> E["Drain and validate on the scene-owning thread"]
    E --> F["Deliver to application or node controller"]
```

The player drains a captured batch of completions at the start of the frame, before `SceneSyncToSystemsFromAssets` and `SceneUpdateSystems`. Apply a result after checking that its owner is current. Edits applied at this boundary feed the regular scene systems and render submission. Jobs submitted during that drain or later in the frame become eligible for delivery at a later drain, including in synchronous debug mode. Bound completion delivery per frame and count the time spent copying results and calling Lua on the owning thread. Keep this pump explicit for applications that drive their own update loop.

Callers receive an opaque handle for polling and cancellation. An optional completion callback and its registry reference stay on the owning thread through delivery and cleanup. Return one terminal outcome per accepted job. Cancel queued work directly and request cooperative cancellation of running work. If the owner expires, drop the stale callback and release its result.

Sort the ready batch by submission sequence for consistent dispatch within a frame. Which frame receives a result still depends on execution time. Consumers can use an input tick or revision to reject late results. Gameplay systems that require deterministic application across frames need a separate tick or batch contract with a fixed merge rule and explicit handling of late work.

### Concurrent access to the scene graph

The scene-owning thread has exclusive access to the live graph. A worker can read an immutable snapshot or a copy of the specific data it needs. Even the current `const` accessors read live storage. For example, `Node:GetWorld()` reads the transform cache, which the scene update swaps, resizes and fills. A hierarchy traversal reads the node and transform stores while the scene owner can add, remove or reparent nodes. Supporting live readers would require a lock protocol across scene systems and bindings. A reader lock held by a long job could delay the next frame's scene update. [Node world accessor](../harfang/engine/node.cpp#L259), [world-matrix storage](../harfang/engine/scene.cpp#L282), [child traversal](../harfang/engine/scene.cpp#L704)

For jobs that need a consistent view of several nodes, have the owner capture the selected transforms, bounds or hierarchy links after the scene systems compute the frame's world matrices. Tag the data with the scene generation and capture tick. A callback can request a capture during `OnUpdate` and let the owner service it at that point. All jobs in a group can use the same capture. Begin by copying the required values per submission. If copying large captures becomes measurable, retain a reference-counted immutable backing store across those jobs and keep it alive until the last reader finishes. Any target indices given to a worker refer to capture entries. The owner resolves an index to a live node and validates its lifetime before applying a result. [Scene update order](../harfang/engine/scene_systems.cpp#L140)

Workers return proposed changes as values. For example, eight jobs can score movement options for the same node. The controller gathers the scores and applies one decision at the frame's completion boundary. For disjoint targets, the owner can apply the results in sequence. For a shared property, assign an owner that merges the proposals by an explicit rule, such as selecting the highest score with a stable tie break. Apply structural changes through the scene owner after revalidating their targets and dependencies. For a physics-controlled node, consume a movement proposal through the physics or gameplay interface that owns its motion. [Physics and scene update order](../harfang/engine/scene_systems.cpp#L156)

Check lifetime and freshness separately. A surviving node can have moved, changed parent or acquired a new target since capture. The controller can reject an obsolete input revision or cap the result's age according to the computation. A late result from an older request must never overwrite a newer accepted decision in the same request stream. Test that eight readers see a consistent capture while the live graph advances, that a late response is discarded after reparenting when it depends on the old parent, and that two jobs targeting the same property follow the chosen merge rule even when their completion order reverses.

## Node ownership and standalone jobs

| Submission | Owner | Delivery |
| --- | --- | --- |
| From a node controller | The exact runtime occurrence of the node and its script attachment. | Supply current values from the ordinary Lua callback. Resolve the live node on completion and let the controller apply the result. |
| From the application or a tool | An explicit application or scene-lifetime token chosen by the caller. | Deliver to the owning Lua VM or C++ code. A scene-scoped owner expires on scene replacement. An application-scoped owner can keep processing independent data across scene changes. |

The node controller can select the worker asset through an ordinary public parameter in the first version. Submit explicitly from `OnUpdate` or another existing callback when work is needed. A Studio **Lua Job** attachment could later store an authored recipe with a worker asset, inputs and a trigger. The runtime can materialize that recipe through the same submission API. This gives one scheduling model to both entry points and keeps standalone jobs usable without a scene-level script.

Give each node-owned request a scene lifetime generation, generational node reference and attachment occurrence token. Keys based only on the source path, node name or slot index can alias across copies and replacements. On the owning thread, check the scene generation, node generation, current attachment and enabled state before every delivery. Invalidate the affected owner on removal, replacement, disable or instance unload. Request cancellation and discard any result that already crossed the worker boundary. Re-enabling a node lets it submit fresh input. This also covers a node deleted and recreated in the same slot while a job is running. [Scene lifetime and references](../harfang/engine/scene.cpp#L51), [node validity](../harfang/engine/scene.h#L266)

Carry the slot and occurrence token through internal callback dispatch. The current traversal supplies a node and its script environment, and two slots can reference the same component. Retain the existing Lua callback arguments and expose a submission context scoped to the current occurrence. Wire invalidation to slot and lifecycle mutations so a disable followed by a re-enable between frame boundaries still expires an older job. [Current callback traversal](../harfang/engine/scene_lua_vm.cpp#L316), [node enable and disable](../harfang/engine/scene.cpp#L477), [script slot mutations](../harfang/engine/scene.cpp#L1629)

Each instance of an authored scene contributes its own node and attachment occurrences. Two copies of a controller share the same cooked program with separate inputs, outstanding handles and results. An unloaded inner instance invalidates its controllers. A job attached to the surviving host node keeps the host's identity. Nested instance tests must cover disabling one host and unloading or replacing just one copy. [Instance loading](../harfang/engine/scene.cpp#L1331), [existing node-script instance contract](SPECS_STUDIO_LUA_CALLBACKS_VSCODE_FEASIBILITY.md#node-scripts-inside-an-instance)

## Studio and VS Code

- Build on source selection, `@harfang` declarations, Luac diagnostics and the existing play asset snapshot. Studio edits the controller and saves its configuration. The player starts the worker service during Play. Luac checks syntax. The player reports load errors, the expected entry function, restricted API failures and invalid input or output with the worker asset path and line when available. Jobs are recreated from the play snapshot on the next launch.
- Use the current VS Code setup to debug submissions and result application in the scene VM. Give worker failures a job ID, asset revision, owner and traceback. Add an explicit **Debug Lua Job** replay mode after the runtime works. Replay a captured input with the restricted worker profile in a dedicated debuggable process or state. This isolates debugger pauses from scene execution. Integrate breakpoints inside several concurrent worker VMs only after a spike verifies hook ownership, pause/resume and stopping the session. Lua exposes one configured debug hook per Lua thread. The production cancellation hook and debugger integration therefore need a deliberate policy. [Lua hooks](https://www.lua.org/manual/5.4/manual.html#lua_sethook)
- On Stop, close admission, invalidate owners, cancel outstanding work and join the workers before destroying the scene VM or releasing runtime resources. Allow a debugger pause to affect replay watchdog timing explicitly. Test stopping a paused replay and stopping regular Play with all workers occupied.

## Windows feasibility probe

An isolated harness used the packaged **Lua 5.4.4** DLL on Windows 11 with an Intel Core i7-10700 (8 physical cores, 16 logical processors). Each OS worker owned and reused one Lua state and called a preloaded integer loop through the Lua C API. Each iteration updated a 32-bit checksum with `(((x ~ i) * 1664525) + 1013904223) & 0xffffffff`. The harness dispatched eight independent calls per sample with distinct seeds and verified the same result for every seed at every worker count. Timings are batch wall time, including dispatch and collecting the eight results. The median uses 25 measured batches per nonempty workload and 41 batches for zero iterations after warm-up. The harness called the DLL through Python's `ctypes.CDLL`, which releases the GIL for the C call. [Python ctypes library calls](https://docs.python.org/3.12/library/ctypes.html#ctypes.CDLL)

| Workers | Empty batch, median | 25,000 iterations per job, median | 1.5 million iterations per job, median | 1.5 million, p95 |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0.145 ms | 2.726 ms | 155.657 ms | 162.441 ms |
| 2 | 0.195 ms | 1.450 ms | 80.627 ms | 91.393 ms |
| 4 | 0.305 ms | 0.841 ms | 39.937 ms | 50.407 ms |
| 8 | 0.309 ms | 0.802 ms | 25.195 ms | 36.321 ms |

Eight workers finished the large batch about **6.2×** faster than one. The smaller batch gained little from four additional workers, and the empty batch became more expensive to dispatch. The probe measures preloaded code and scalar values. Production sizing requires integrated measurements of VM startup, transport, watchdog overhead and contention with rendering and physics.

## Delivery and acceptance

| Slice | Deliverable | Acceptance |
| --- | --- | --- |
| 1. Standalone runtime | Implement the minimum reusable scheduler and one-shot Lua service. Bind submit, poll, cancel and drain, then run a native or Lua sample that divides useful work among up to eight jobs. | Peak concurrency stays at eight even under saturation. An extra request queues within capacity or receives busy. Verify independent VM globals, owned data, rejected payloads, errors, timeout and shutdown. |
| 2. Node controller and player | Supply the service to the native player and expose owner-scoped submission from ordinary scene callbacks. Reuse cooked source mapping and existing parameters. | A frame continues while a job runs. Delivery occurs on the owning thread. Test detach, replacement, disabled nodes, generation reuse and completions arriving during shutdown. Two nested scene instances get independent results. Run the instance fixture with normal scene resource loading. |
| 3. Studio authoring and debugging | Integrate job asset selection and diagnostics with the inspector and VS Code play. Add a job recipe control only if the controller path needs it. Investigate replay debugging. | A saved job can be located, checked and run from the prepared play session. A failed worker reports its source location. Measure dispatch, copy and VM startup cost, queue wait, peak job memory, render/physics contention and frame p95 with 1, 2, 4 and 8 workers. |

Use the probe as a baseline for a realistic workload. Compare the synchronous implementation, one background worker and multiple workers with both a small and a large payload. Keep a multiworker default only where it reduces result latency or main-thread frame cost under normal render and physics load. Validate Windows first and add macOS and Linux smoke tests before claiming desktop support. Treat the web target as a separate port, since the current Emscripten configuration needs a threading and deployment review. [Current build flags](../CMakeLists.txt#L169)

For one engineer, budget **2–4 weeks** for the focused standalone proof and **4–8 weeks total** for a Windows slice with node ownership, Studio authoring and runtime diagnostics. These are planning estimates for the minimum scheduler and job contract. A general-purpose scheduler covering the full task-group and nested-wait specification, persistent worker sessions and concurrent worker breakpoints each need their own estimates after the corresponding prototypes.
