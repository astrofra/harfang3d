# Native macOS dialogs in the Lua package

The installed binaries from November 11, 2026 predated the Cocoa implementation
in `7a8a162` (November 12). Those binaries returned immediately from the file
selectors. Rebuilding the current source provides real `NSOpenPanel` and
`NSSavePanel` dialogs.

A separate focus defect affected a dialog opened immediately after `NewWindow`:
AppKit could still have neither a key window nor a main window. `CompletePanel`
now remembers the first visible window able to become key in that case, and
restores it after either accepting or cancelling the panel.

## Build and installation

From the repository root:

```bash
bash rebuild_hg_lua.sh Release
```

The default installation is `../install/lua`. The script sets
`HG_LUA_INSTALL_DIR=.` so that the interpreter and module are installed directly
there, instead of leaving consumers with an older copy beside `hg_lua/`.
It builds the Lua runtime, AssetC and enabled companion tools, then installs
the `lua` and `assetc` components. It does not open interactive dialogs.

Expected paths include:

```text
../install/lua/lua
../install/lua/harfang.so
../install/lua/assetc/assetc
../install/lua/harfang/assetc/assetc
```

`BUILD_DIR`, `INSTALL_DIR`, `FABGEN_DIR`, `FABGEN_VENV_DIR`, `PYTHON_EXE` and
`CMAKE_GENERATOR` can override the existing defaults. The default generator is
Ninja when available, otherwise Unix Makefiles; use the generator matching an
existing cache. `BUILD_JOBS` is a positive integer, defaulting to 2.

```bash
BUILD_JOBS=4 INSTALL_DIR="$PWD/../install/lua" bash rebuild_hg_lua.sh Release
```

## Interactive regression check

From the repository root, using the default installation:

```bash
HARFANG_INSTALL="$(cd .. && pwd)/install/lua"
export LUA_CPATH="$HARFANG_INSTALL/?.so;;"
"$HARFANG_INSTALL/lua" tutorials/native_file_dialogs.lua open "$PWD" accept
"$HARFANG_INSTALL/lua" tutorials/native_file_dialogs.lua save "$PWD/check.json" cancel
"$HARFANG_INSTALL/lua" tutorials/native_file_dialogs.lua folder "$PWD" accept
```

Run each mode with both `accept` and `cancel`, performing the requested action
in the panel. `open` and `folder` take an initial directory; `save` takes a
suggested full path. The file filter is `*.json`. Try paths with spaces,
apostrophes and accented characters as well.

The tutorial opens its panel immediately after creating a window to exercise
the focus regression. It asserts the expected boolean result, a nonempty UTF-8
path on acceptance, an unchanged input/output path on cancellation, and restored
window focus. It never writes the selected file. Cocoa may return a differently
normalized Unicode spelling of the same filesystem path.

## Observed validation — December 6, 2026

On macOS Apple Silicon, the Release build and both component installs completed.
All six native selector cases passed: open, save and folder, each accepted and
cancelled. In each case window focus changed from false before the dialog to
true after it. Accepted paths with spaces, apostrophes and accents matched the
requested filesystem paths; cancelling preserved the input path. The existing
fixture was unchanged and choosing a save path did not create a file.

If a consumer still returns immediately, check its `LUA_CPATH`: it must load the
rebuilt `INSTALL_DIR/harfang.so`. An old nested `hg_lua` installation is not
removed automatically. Keep the installed shared libraries beside the module.
