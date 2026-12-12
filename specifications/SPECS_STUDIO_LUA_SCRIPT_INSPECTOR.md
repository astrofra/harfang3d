# Studio Lua script authoring and inspector

Proposed implementation, 12 December 2026.

This specification covers script selection, compilation checks, and public parameters for Lua scripts attached to nodes. It extends the authoring workflow in the [Studio Lua callbacks and VS Code play mode study](SPECS_STUDIO_LUA_CALLBACKS_VSCODE_FEASIBILITY.md). Studio reads parameter declarations from comments in the Lua source. VS Code remains the source editor and debugger.

## Authoring workflow

1. Select a node and choose **Add Component → Script**. The inspector also offers **Choose Script…** for an existing attachment. Both actions open the same searchable picker of project Lua source files, including files that are new or have a failed asset build. Display project-relative paths so files with the same basename can be distinguished.
2. Select a file to attach it. The inspector shows its path, a compilation status, **Test Compilation**, and **Open in VS Code**. Attaching a file with a syntax error is allowed so the author can fix it in place. Studio keeps the attachment and reports what failed. A missing source stays visible and can be relinked.
3. If the file declares public parameters, Studio displays them below the script path. Each field shows its effective value. A field with a saved override offers **Reset to Default**. Saving changes to the Lua header refreshes these fields without adding an undo entry or dirtying the scene.
4. **Prepare Play in VS Code** validates and cooks the project inputs for the session. The player reads the cooked bytecode and parameter declarations from that session. Changes saved in VS Code or made in Studio take effect on the next prepared session.

Use the existing project source index and asset mapping. Store the same project-relative asset path that the runtime already uses. A new `.lua` file uses its project-relative source path as its asset key until the cook report is available. The picker accepts project Lua source files and resolves them within the project root. Instantiated nodes show their script and effective values as read-only. **Open Source Scene** opens the authored scene and selects the node if its name and script slot identify it uniquely.

Adding or replacing a script is one undoable operation. Replacing with a different asset creates a new attachment at the selected slot using that asset's defaults. Undo restores the previous asset and overrides. Selecting the same asset requests a fresh check and keeps the attachment. Preserve neighbouring slots, including in older files with sparse slots or shared component references. [Current node slot setter](../harfang/engine/scene.cpp#L1623)

## Compilation check

Run the `luac` executable from the same Studio toolchain used by `assetc`. Validate an immutable copy of the saved source bytes with `luac -p -`, send the bytes to standard input, and close the input stream. Capture diagnostics and remap `stdin:<line>` to the source file. Run the process on a worker and use the same source revision for compilation and metadata parsing. The check works on saved source, creates no bytecode output, and executes no Lua. [Vendored compiler implementation](../extern/lua/src/luac.c#L169)

| Status | Inspector behaviour |
| --- | --- |
| **Checking** | Keep the attachment visible and show pending status. |
| **Compiles** | Confirm that the selected saved file passed the Lua compiler. |
| **Lua error** | Show the compiler message with file and line where available. Open the error location in VS Code. |
| **Source missing** | Keep the asset key and overrides. Offer **Choose Script…** to relink it. |
| **Compiler unavailable** | Report the missing or unusable toolchain. Leave the file and parameters available. |

Check a script after selection, after an explicit **Test Compilation**, and after saves of attached sources. Coalesce repeated saves. Cache results by project, source identity, content revision, and toolchain identity so multiple attachments reuse the same result. An explicit test reruns the compiler against the latest saved bytes. Discard results from older revisions or a previous project. Drawing the inspector reads cached state.

Compilation status and parameter diagnostics are independent. A file with valid Lua syntax can still contain an invalid Harfang declaration. A valid declaration can still be displayed and edited while the Lua body has a syntax error. A session requires a successful asset build. Module resolution and callback behaviour are exercised when the player starts.

## Public parameters in Lua source

Use one version marker and one JSON object per parameter. Lua treats the declarations as comments. Keep the records in the leading comment header, where authors can read them alongside the behaviour.

```lua
-- @harfang version 1
-- @harfang param {"name":"pulse_hz","type":"float","default":1.0,"label":"Pulse rate","min":0.1,"max":10.0,"step":0.1}
-- @harfang param {"name":"pulsing","type":"bool","default":true}
-- @harfang param {"name":"flash_count","type":"int","default":3,"min":0}
-- @harfang param {"name":"display_name","type":"string","default":"Left cube"}

function OnAttachToNode(node)
	print(display_name .. " pulses at " .. tostring(pulse_hz) .. " Hz")
end
```

### Header and validation rules

- Read leading whitespace and comments, including an optional UTF-8 BOM, an optional first shebang line, and ordinary licence comments. Recognize Harfang directives only in single-line comments before the first Lua token. Skip ordinary Lua long comments with their matching delimiters. Preserve source line numbers for diagnostics.
- `-- @harfang version 1` starts the schema. Each following `-- @harfang param` contains exactly one JSON object on that line. A file with no Harfang directives has no declared schema. Report malformed directives, missing or repeated version markers, unsupported versions, unknown keys, duplicate JSON keys, and duplicate parameter names.
- `name`, `type`, and `default` are required. The name is a case-sensitive ASCII Lua identifier. Reject Lua keywords, VM-provided names such as `hg`, `G`, `_G` and `interface`, and known callback names. The name is both the Lua variable and the stored override key. `label` changes the Inspector caption and `description` supplies tooltip text. Their absence leaves the parameter name and control visible.
- `min`, `max`, and `step` apply to numeric fields. Bounds are inclusive and the declaration's default must satisfy them. `step` must be positive and controls the widget increment. Values must fit the declared type. The inspector reports an invalid proposed edit and preserves the previous saved override.

| Type | Default and saved value | Inspector control |
| --- | --- | --- |
| `bool` | JSON boolean | Checkbox |
| `int` | JSON integer in the signed 32-bit range | Integer field |
| `float` | JSON number within the finite 32-bit float range. Round to the stored float precision. | Numeric field |
| `string` | UTF-8 JSON string, including empty strings. Reject embedded NUL. | Text field |

Controls follow declaration order. The first version uses the engine's existing scalar parameter types. [Script parameter representation](../harfang/engine/script_param.h)

### Defaults, overrides and Undo

- Display the declared default unless this attachment has a valid saved override. Serialize only explicit overrides in the existing scene parameter map. Opening the inspector and changing a source default leave scene data untouched. Two nodes using the same script can save different values.
- Editing a value creates or updates an override and uses Studio's existing undo transaction for the field. **Reset to Default** removes the entry so later changes to the source default propagate. Add an erase operation to the existing parameter map API. Use the existing scene JSON and binary representation. Verify that save, reload, Undo/Redo, copy/paste and play snapshots retain the distinction between an inherited default and an explicit override.
- When a name is removed or renamed, its saved entry remains recoverable in **Unmapped Overrides** until the author removes it. A type change or narrowing a range can also invalidate an override. Flag the saved value, use the new default, and let the author explicitly edit or reset it. A label change preserves the override. Studio and the runtime use the same validation rules.
- An invalid declaration shows an error with the header line. Studio can show the last valid schema from this session for reference, with its fields read-only. Keep saved overrides visible and recoverable even after reopening the project. Suppress stale default values in new play builds.

### Runtime and asset contract

Use one native parser for the source header in Studio and `assetc`. For annotated scripts, `assetc` writes a versioned `.luaparams` companion beside the cooked script, for example `scripts/pulse.lua.luaparams`. It includes ordered declarations, their defaults, and an identity that binds the companion to its bytecode revision. Package it through the normal compiled asset pipeline, including Windows debug builds and stripped release builds. The compiler report records both outputs under the same source input.

Stage bytecode and metadata from the same saved revision. The bundled compiler's `-n` option records the workspace path in debug bytecode while reading the staged source. A schema error is an asset build error. Publish the asset group only when both outputs are ready, and clear the companion when the header is removed. Include the metadata format and parser version in the cook cache key for annotated scripts. The player uses a completed asset generation, and the loader rejects a corrupt or mismatched companion with a script-specific diagnostic. [Lua asset compilation](../tools/assetc/assetc.cpp)

`SceneLuaVM` reads the companion through the same asset provider used for the Lua chunk. For annotated scripts, run the chunk to define the callbacks, then install declared defaults and valid saved overrides into each attachment's own environment. The effective values are ready for `OnAttachToNode` and frame callbacks. Public variables should be read in those callbacks, since top-level code defines the behaviour before the VM applies the initial parameters.

Install all initial values before issuing change notifications. Preserve the existing initial `OnSetScriptValue(name)` notification for each valid explicit override. Applying a default does not emit a notification. Runtime changes through `SetScriptValue` retain their existing notification behaviour. Invalid and removed overrides stay serialized for authoring recovery, with a diagnostic when the runtime omits them. [Current parameter application](../harfang/engine/scene_lua_vm.cpp#L68)

### Existing scripts and projects

Scripts without the header keep their current runtime behaviour, including their own Lua initializers and existing scene overrides. In play-only authoring, Studio continues to show stored overrides for those scripts. An explicit legacy edit mode can still use the Lua `interface` table. An annotated script's inspector uses its source declarations in either mode.

An author can migrate an existing script by adding a header with the same parameter names and types. Existing compatible overrides carry over. Source defaults in the header then become authoritative for that attachment. Choosing a file, parsing a header and testing compilation use no Lua execution. In play-only authoring, opening a scene and editing its overrides leave the chunk dormant. Projects with explicit legacy viewport execution can still apply inspector edits to their live VM and trigger its existing parameter notification.

## Implementation and acceptance

| Slice | Main changes | Acceptance |
| --- | --- | --- |
| Source picker and compiler diagnostics | Extend the node script inspector and reuse project source resolution. Add a background check using the bundled toolchain and source navigation. | A newly saved broken script is selectable. The inspector opens the correct error line in VS Code. Fixing and saving clears the diagnostic. A file named with spaces or non-ASCII characters resolves correctly. Running the check on a fixture with top-level side effects produces none. |
| Declarative inspector | Implement the shared source parser and typed controls. Add undoable override removal and retain unmapped entries. | Parameters appear with edit-time Lua disabled. Two attachments show independent overrides. Undo, save/reopen, reset, invalid ranges, rename and type changes behave consistently. Duplicate declarations and unknown versions identify their header lines. |
| Cooked parameters and player integration | Emit the companion from `assetc`, include it in packaging, and apply effective values in the scene VM. | Studio Play and an ordinary cooked runtime see the same saved values. Defaults appear before the first attach callback. Debug and release builds both carry them. Removing a header removes its cooked companion on an incremental cook. Two instances of a scene keep independent state and read the authored overrides. |

Cover empty headers, legacy scripts, missing files and tools, a save arriving during validation, and switching projects while a check is running. Use the Lua node callbacks tutorial as an end-to-end fixture by declaring `pulse_hz` in its header and editing the two cube attachments independently.

A local probe of the bundled Windows toolchain confirmed that `luac -p -` accepts a saved chunk with a top-level `error()` without running it, returns a numbered diagnostic for invalid Lua, and accepts a UTF-8 BOM with a shebang and CRLF line endings.
