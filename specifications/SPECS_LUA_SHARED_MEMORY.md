# lua-shm · Shared memory for C and Lua

**Implementation specification · Windows x64 · 25 December 2026**

**Purpose.** Let two local processes exchange arbitrary bytes through a named region of memory. Either side can use Lua 5.4, the public C ABI or compatible operating system calls. Programs choose their own names, byte layouts, encodings and synchronization conventions.

**Delivery.** Maintain `lua-shm` in the standalone [lua-shared-memory-adapter repository](https://github.com/astrofra/lua-shared-memory-adapter) with one CMake project and one release version. Ship a single plugin, `shm.dll`. Its default build exposes the C ABI and the FABGen binding through `luaopen_shm`. Lua code loads it with `require("shm")`. The same sources support a C-only build.

This document is the complete implementation handoff. A plain Lua interpreter and a small C program are sufficient to demonstrate interoperability. Application protocols and their adapters live in the projects that use the plugin.

## 1. Deliverables and dependency direction

| Artifact | Responsibility | Required dependencies |
| --- | --- | --- |
| `shm.dll` | Implement named memory regions, mutexes, events and process exit notification. Export the C API and, by default, `require("shm")` through `luaopen_shm`. | Windows APIs and the selected C/C++ runtime. The Lua-enabled build also imports the host’s shared Lua 5.4 runtime. |
| `shm.h` and import library | Provide the same C declarations and exported C symbols for either build. | A C or C++ compiler for development |
| C and Lua examples | Demonstrate a producer and consumer, including bidirectional acknowledgement. | One compatible build of `shm.dll` per process and its runtime dependencies |
| Build and validation material | Standalone CMake project, FABGen description, tests, installation instructions and license notices. | Compiler and CMake. Python and FABGen are needed only to regenerate the Lua binding. |

The Lua binding loads into an existing interpreter without starting a second VM. Native clients using the default DLL also need the Lua runtime, even when they only call C functions. They can choose `SHM_BUILD_LUA=OFF` to remove that dependency. The two builds share the same C ABI, source and tests. Install only one variant in a given application directory.

Keep a single top-level CMake entry point in `lua-shm`. Build and test from a clean checkout. Avoid parent targets, sibling checkouts and application-specific SDKs, environment variables or build options. The plugin never imports application adapters.

## 2. Memory and naming model

A region is a named, paging-file-backed mapping of bytes shared by local processes. The creator chooses the length and the name. **The application owns every byte, including byte zero.** Do not insert headers, magic numbers, counters, locks, terminators or alignment padding into the visible data. Only the region size and the validated access range bound a transfer. Applications can write binary or text data with no required framing.

- **Names.** Accept a nonempty UTF-8 name with an explicit length. Reject invalid UTF-8, embedded NULs and backslashes in the logical name. On Windows, convert losslessly to UTF-16 and prefix exactly `Local\` once. Accept at most 240 UTF-16 code units before the prefix. Preserve case and spelling. Use non-inheritable handles. Use the caller's default Windows object permissions. Cross-session and remote access are outside v1.
- **Creation.** Create exclusively. An existing name must fail without modifying the existing object or retaining a handle to it. Return a distinct error for a name already occupied by another kind of kernel object. A fresh mapping starts zero-filled. All three object types have independent caller-supplied names and share the Windows named object namespace.
- **Opening.** Open an existing object only. For a mapping the caller supplies the requested byte extent and read-only or read/write access. Map from offset zero. The exposed length is the requested extent, even if the underlying mapping is larger. Fail if the operating system cannot map that extent. Do not infer the original logical size from page rounding. Applications agree on the size separately.
- **Bounds.** A region length must be positive and representable by the target. Offsets are zero-based. Validate `offset <= extent` and `length <= extent - offset` before pointer arithmetic or allocation. A zero-byte transfer at the end succeeds. A write through a read-only handle fails. Reject any invalid transfer as a whole.
- **Lifetime.** Closing a local handle releases its view and handle only. Keep other processes' views usable until their owners close them. After the last reference is gone, a later exclusive create starts a new object. There is no persistent file or explicit system-wide delete operation.
- **Data ownership.** Reads copy into caller-owned storage. Writes copy from the supplied bytes before returning. Lua receives immutable binary strings. Exposing process addresses, foreign userdata layouts or a mutable pointer into a mapping is outside v1.

A mapping alone provides no message boundaries, atomic multi-byte update, initialization barrier or peer liveness guarantee. Applications decide who writes, when a value is ready and how to recover from a failed participant.

## 3. C ABI v1

Publish a C-compatible header with C++ linkage guards. Use the Windows x64 C calling convention, exported names as listed below, fixed-width integers and an opaque `ShmHandle`. Keep the object kind and granted access in native implementation state. A valid handle of the wrong kind must fail cleanly.

The only operation returning a value directly is `shm_abi_version()`, a `uint32_t` with major in the upper 16 bits and minor in the lower 16 bits. Version 1.0 is `0x00010000`. Every other operation returns an `int32_t` status. Use the following parameter abbreviations in the order shown.

| Term | C representation |
| --- | --- |
| `name` | `const char *bytes`, then `uint32_t byte_count`, excluding a terminator |
| `out` | `ShmHandle **`, initialized to null before any fallible operation |
| `handle` | Borrowed `ShmHandle *` of the indicated kind |
| `extent`, `offset`, `length` | `uint64_t` byte counts |
| `access` | `uint32_t`, 1 for read-only, 2 for read/write |
| `timeout` | `uint32_t` milliseconds. Zero polls. Reserve `0xffffffff` and reject it in v1. |

| Export and ordered parameters | Behaviour |
| --- | --- |
| `shm_v1_create(name, extent, out)` | Create an exclusive read/write region. |
| `shm_v1_open(name, extent, access, out)` | Open an existing region with the specified access. |
| `shm_v1_size(handle, uint64_t *extent_out)` | Return the accessible extent. |
| `shm_v1_read(handle, offset, void *destination, length)` | Copy exactly the requested bytes into a writable caller buffer. |
| `shm_v1_write(handle, offset, const void *source, length)` | Copy exactly the requested bytes from the caller. |
| `shm_v1_mutex_create(name, out)`, `shm_v1_mutex_open(name, out)` | Create an initially unowned mutex or open an existing one. |
| `shm_v1_lock(handle, timeout)`, `shm_v1_unlock(handle)` | Acquire or release on the owning thread. See the abandonment rule below. |
| `shm_v1_event_create(name, out)`, `shm_v1_event_open(name, out)` | Create an initially nonsignaled auto-reset event or open an existing one. |
| `shm_v1_signal(handle)`, `shm_v1_wait(handle, timeout)` | Signal one event or wait for a signal. |
| `shm_v1_process_open(uint32_t pid, out)` | Open an existing local process for synchronization only. Reject PID zero. |
| `shm_v1_wait_event_or_exit(ShmHandle *event, ShmHandle *process, timeout)` | Wait for an event or process termination. Return `OK` for the event, `EXITED` for termination and `TIMEOUT` on expiry. |
| `shm_v1_close(ShmHandle **slot)` | Release a valid local handle and null the caller's slot. A null handle in a valid slot succeeds. |

Status values are part of the ABI. Prefix the names below with `SHM_` in the C header and expose the short names on the Lua module. Preserve their values across compatible releases.

| Value | Name | Meaning |
| ---: | --- | --- |
| 1 | `OK` | Completed successfully |
| 0 | `TIMEOUT` | A finite wait expired without acquiring the object |
| −1 | `INVALID` | Invalid arguments, name, access mode or object kind |
| −2 | `EXISTS` | Exclusive creation encountered an existing object of this kind |
| −3 | `NOT_FOUND` | The requested named object does not exist |
| −4 | `ACCESS` | Access denied or write attempted through a read-only view |
| −5 | `RANGE` | Invalid extent or transfer outside the exposed view |
| −6 | `STATE` | Invalid ownership or operation on a closed local object |
| −7 | `ABANDONED` | The previous mutex owner exited. The library has released the acquired mutex. |
| −8 | `NAME_CONFLICT` | A different object kind already uses this name |
| −9 | `SYSTEM` | Other operating system, allocation or internal failure |
| −10 | `EXITED` | The process being watched has terminated |

A null transfer buffer is valid only for a zero-byte transfer. The caller must supply a buffer of the declared size and must not retain an alias to a closed handle. A null output slot itself is invalid. No C++ exception, allocator ownership, platform handle or STL type crosses the ABI. An error must release partially acquired resources. The binding checks the major and required minor version before opening objects. Preserve existing symbols and semantics for compatible extensions. Use distinct versioned symbols for incompatible changes.

## 4. Synchronization and failure handling

Mappings, mutexes and events are independently usable. Reads and writes never acquire an implicit lock. When peers update a compound value, both use the same named mutex across the entire transaction. Keep the critical section short. Release the mutex before waiting on an event or performing blocking file I/O.

- Give each local handle one owner thread. A C client must not race an operation with close. Separate threads can open their own handles. Balance every successful lock with an unlock on the acquiring thread. Reject an unmatched unlock and explicit close while that handle owns a lock.
- If Windows reports an abandoned mutex, release the acquired mutex and return `ABANDONED`. The caller must treat the data as suspect. The library cannot mark an application record valid. Applications needing crash recovery must define a commit marker or establish a fresh region.
- A signal wakes one waiter or remains pending until consumed. Multiple signals can coalesce. Events are unsuitable for counting messages. Use a sequence number or an acknowledgement when every update matters.
- A process watch owns a non-inheritable handle opened once with `SYNCHRONIZE`. Keep that handle until close, even if the numeric PID is reused. Closing the watch never terminates the process. Use a single `WaitForMultipleObjects` wait with the event first, the process second and wait-all disabled. If both are signalled, consume the event first. Do not poll the PID or busy-wait. A wait failure is distinct from a timeout and from process exit.
- Use finite waits and let the caller decide how to respond to peer exit or delay. Closing one endpoint does not imply a protocol-level disconnect. No background thread, automatic reconnection or global application state is required.

## 5. Lua contract and FABGen

Use the Lua extension backend with a dedicated binding description, an isolated generated output directory, a unique native prefix and distinct bound type names such as `ShmRegion`, `ShmMutex`, `ShmEvent` and `ShmProcess`. Target stock 64-bit Lua 5.4 first. Bind against the same shared Lua runtime as the host. The generated module owns neither the interpreter nor the application's event loop.

| Lua operation | Successful result |
| --- | --- |
| `shm.AbiVersion()` | Native ABI version as an integer |
| `shm.Create(name, size)`, `shm.Open(name, size, access)` | An owning region. Access is explicitly `"r"` or `"rw"`. |
| `region:Size()` | Accessible byte count |
| `region:Read(offset, length)` | A binary Lua string of exactly that length, including any zero bytes |
| `region:Write(offset, bytes)` | `true`. The string's full byte count determines the transfer length. |
| `shm.CreateMutex(name)`, `shm.OpenMutex(name)` | An owning mutex |
| `mutex:WithLock(timeout_ms, callback)` | `true` after the callback returns and the lock is released. The callback takes no arguments and returns no values. |
| `shm.CreateEvent(name)`, `shm.OpenEvent(name)` | An owning auto-reset event |
| `event:Signal()`, `event:Wait(timeout_ms)` | `true` on success |
| `shm.OpenProcess(pid)` | An owning process watch with no control over the target process |
| `event:WaitOrExit(process, timeout_ms)` | `true` for the event. Return `nil, shm.EXITED, message` for process exit or `nil, shm.TIMEOUT, message` on expiry. |
| `object:Close()` | `true`, also on a repeated close |

For an operational error return `nil, status, message`. Export the status constants from the Lua module. A timeout uses the same convention with `shm.TIMEOUT`. Preserve the distinction between an empty string, a timeout and an error. Reject bad argument types and non-integral, negative or unrepresentable counts before conversion. Use Lua integers throughout. Check for embedded NULs in names using the original Lua string length.

The callback in `WithLock` must run through a protected call and cannot yield. Never invoke it on timeout or abandonment. Release the lock before propagating a callback error. Reject closing the held mutex within the callback. A finalizer provides a fallback for unreleased objects. Explicit close remains the normal path.

**Binding detail.** The inspected [FABGen revision](https://github.com/astrofra/FABGen/tree/bbfd5594a238b399068c6344d306e0ffca79116a) uses NUL-terminated conversion paths in `lib/lua/std.py` and `lib/lua/stl.py`. Use a length-aware converter or minimal binding glue with `lua_tolstring` and `lua_pushlstring` for binary payloads. Validate names before conversion. Check the actual return conventions and lifetime behavior in generated bindings. Do not fork the generator or expose raw mapping pointers to Lua.

## 6. Standalone build and installation

- Build one shared library target named `shm`. Compile the C++ implementation and C exports into that target. With `SHM_BUILD_LUA=ON` (default), compile the generated Lua binding into the same target. Keep tests and examples separate. No second plugin DLL, SDK bridge or application-specific build option is required.
- Discover the shared Lua 5.4 runtime, headers, import library and interpreter through standard CMake inputs. Allow `SHM_FABGEN_PATH` for binding generation. With `SHM_BUILD_LUA=OFF`, skip Lua discovery, Python, FABGen and all binding sources. This build exports the same C API without `luaopen_shm` or a Lua import.
- Install `shm.dll`, the C header and import library. Label release packages by architecture and Lua support. Use distinct build and staging directories for the two variants to avoid overwriting the DLL. In a Lua installation make `shm.dll` discoverable via `package.cpath` and its runtime dependencies resolvable by the OS loader. Leave the global search path unchanged. Document the compiler, architecture, Lua ABI, runtime dependencies and redistribution notices.
- Provide exact build, install and test commands for both configurations. Validate a relocated installation with the build tree unavailable. Run the installed examples without CMake, Python, FABGen or a local source checkout.

## 7. Examples and interoperability

### Repeated transfers with a mutex

Use a fresh base name per run. Pass names and capacity to the peers as example arguments. The producer creates one 64 KiB mapping, a mutex and two auto-reset events. The consumer opens them after creation. Give the consumer read-only access to the region. The following convention belongs solely to the examples.

1. The producer acquires the mutex and writes a little-endian 32-bit sequence number, a little-endian 32-bit length and a payload that includes zero bytes. It releases the mutex and signals the ready event.
2. The consumer waits, acquires the mutex, checks that the length fits after the eight example bytes and copies the payload. It releases the mutex before comparing the data and signalling acknowledgement.
3. The producer waits for that acknowledgement before publishing another record. Exchange a zero-length payload and a maximum-length payload as well. On timeout, fail with a diagnostic and close resources.

Also supply a bare region test that writes to byte zero without any metadata. A third-party native program must be able to read those bytes directly using the Windows mapping name.

### One JSON document and one PNG

This example shows how two ordinary Lua programs can agree on their own file layout. The first eight bytes contain two little-endian lengths. UTF-8 JSON follows, then the original PNG bytes. Only the two programs know that layout. The same calls work for a table of floats or a compressed archive. The plugin needs no JSON parser, image codec or Base64 conversion.

Use a fresh name for each run. Start `lua send.lua sample42 input.png` first. Once it prints `ready`, start `lua receive.lua sample42 output.png` in another process. Use a new output file. Both scripts agree on an 8 MiB region. The writer publishes once and keeps the objects alive until the reader acknowledges its private copy. With a single writer and no further updates, the two events suffice.

**Sender**

```lua
local shm = require("shm")
local name = assert(arg[1])
local input <close> = assert(io.open(arg[2], "rb"))
local json = '{"media":"image/png"}'
local png = assert(input:read("a"))
local size = 8 * 1024 * 1024
assert(8 + #json + #png <= size)
local region = assert(shm.Create(name, size))
local ready = assert(shm.CreateEvent(name .. ".ready"))
local copied = assert(shm.CreateEvent(name .. ".copied"))
assert(region:Write(0, string.pack("<I4I4", #json, #png)))
assert(region:Write(8, json))
assert(region:Write(8 + #json, png))
assert(ready:Signal())
print("ready")
io.flush()
assert(copied:Wait(30000))
copied:Close()
ready:Close()
region:Close()
```

**Receiver**

```lua
local shm = require("shm")
local name = assert(arg[1])
local region = assert(shm.Open(name, 8 * 1024 * 1024, "r"))
local ready = assert(shm.OpenEvent(name .. ".ready"))
local copied = assert(shm.OpenEvent(name .. ".copied"))
assert(ready:Wait(30000))
local header = assert(region:Read(0, 8))
local n, m = string.unpack("<I4I4", header)
assert(n <= region:Size() - 8 and m <= region:Size() - 8 - n)
local json = assert(region:Read(8, n))
local png = assert(region:Read(8 + n, m))
assert(copied:Signal())
copied:Close()
ready:Close()
region:Close()
print(json)
local output <close> = assert(io.open(arg[2], "wb"))
assert(output:write(png))
```

Verify that the printed JSON matches the input and compare the PNG files byte for byte. Replace either endpoint with a C program using `shm.h` and the same offsets. The disk files here supply the input and a convenient check. The processes exchange the bytes entirely through shared memory.

## 8. Acceptance criteria

| Test | Required observation |
| --- | --- |
| Clean build | Configure and test each variant in a fresh tree without host SDKs or graphics packages. Build the C-only variant without Lua, Python or FABGen installed and run C → C. |
| Packaging and dependencies | Inspect imports and exports. Each package ships one plugin DLL. The default DLL supports both a C client and a plain Lua interpreter. The C-only DLL exposes the same C symbols and runs without Lua installed. Neither variant imports an application library. |
| Language interoperability | Run Lua → Lua, C → Lua and Lua → C exchanges across separate processes using the same installed library. Compare every payload byte. Compile the native consumer as C. |
| Cross-build exchange | Run a C client using the C-only variant against a Lua client using the default variant in another process. Verify the same bytes and synchronization semantics. |
| Independent interoperability | A Win32 caller using only the OS API creates a mapping the Lua module opens, and observes data in a mapping the Lua module creates. Verify the starting offset, names and extent. |
| Binary integrity | Round-trip all 256 byte values, interior and trailing zeros, empty strings, unaligned ranges and a payload larger than 4 MiB. Check the final byte and exact-end zero-length access. |
| Mixed payloads | Exchange a JSON document and a PNG using the example layout. Check the exact byte counts and content with Lua and C endpoints. |
| Invalid operations | Reject an out-of-range slice, overflow-sized arguments, invalid names, a missing object, a wrong kind, a duplicate creator and writes to a read-only view. Existing data remains intact. |
| Synchronization | Check timeout, early signal, auto-reset, cross-process exclusion and an exception inside a protected callback. Terminate a lock owner and verify abandonment handling. |
| Process exit | Exercise event first, process exit first, both ready, timeout, invalid PID and early watch close. Verify event priority, distinct return codes and no leaked handles. Closing the watch leaves a live child running. |
| Lifetime | Check repeated close, use after close in Lua, GC fallback, survival of an independently opened view and exclusive recreation after final release. Repeat cycles and inspect handles for leaks. |
| Isolation | Run two independent exchanges concurrently. Closing or stalling one pair must leave the other pair usable. |
| Compatibility | Verify version reporting and an incompatible ABI rejection. Test a relocated installation from a path containing spaces and non-ASCII characters. |

Publish a validation note with revisions, commands and results. Report cold open time, median and 95th-percentile round-trip times for small messages and copy throughput for a larger buffer. Distinguish the C and Lua measurements.
