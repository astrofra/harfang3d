-- Manual checks for the native HARFANG file dialogs.
--
-- Usage:
--   lua tutorials/native_file_dialogs.lua open  <initial_dir>  accept|cancel
--   lua tutorials/native_file_dialogs.lua save  <suggested>    accept|cancel
--   lua tutorials/native_file_dialogs.lua folder <initial_dir> accept|cancel
--
-- The script only opens a selector. It never creates or changes the chosen
-- file or directory.

local hg = require("harfang")

local function build_json_filters()
    local filters = hg.FileFilterList()

    local json_filter = hg.FileFilter()
    json_filter.name = "JSON files"
    json_filter.pattern = "*.json"
    filters:push_back(json_filter)

    return filters
end

local function show_dialog(mode, initial_path)
    local title = "Native dialog check - " .. mode
    local filters = build_json_filters()

    if mode == "open" then
        local accepted, path = hg.OpenFileDialog(title, filters, "", initial_path)
        return accepted, path, ""
    end

    if mode == "save" then
        -- The native dialog infers the parent directory and the name.
        local accepted, path = hg.SaveFileDialog(title, filters, initial_path)
        return accepted, path, initial_path
    end

    if mode == "folder" then
        local accepted, path = hg.OpenFolderDialog(title, "", initial_path)
        return accepted, path, ""
    end

    error("unknown mode: " .. tostring(mode))
end

local function check_result(mode, expected, accepted, path, input_path)
    assert(type(accepted) == "boolean", "dialog must return a boolean")
    assert(type(path) == "string", "dialog must return a path string")

    print("mode: " .. mode)
    print("accepted: " .. tostring(accepted))
    print("path: " .. path)
    print("input path: " .. input_path)

    if expected == "cancel" then
        assert(not accepted, "expected cancel but the dialog accepted")
        assert(path == input_path, "in/out path must stay unchanged on cancel")
    else
        assert(accepted, "expected accept but the dialog cancelled")
        assert(#path > 0, "accepted path must not be empty")
        assert(utf8.len(path) ~= nil, "accepted path must be valid UTF-8")
    end
end

local function run_check(window, mode, initial_path, expected)
    local focused_before = hg.WindowHasFocus(window)
    local accepted, path, input_path = show_dialog(mode, initial_path)
    local focused_after = hg.WindowHasFocus(window)

    print("window focused before dialog: " .. tostring(focused_before))
    print("window focused after dialog: " .. tostring(focused_after))
    assert(focused_after, "window did not regain focus after the dialog")

    check_result(mode, expected, accepted, path, input_path)
end

local mode = arg[1] or "open"
local initial_path = arg[2]
local expected = arg[3] or "cancel"

if initial_path == nil or initial_path == "" then
    if mode == "save" then
        initial_path = "native-dialog-check.json"
    else
        initial_path = "."
    end
end

assert(mode == "open" or mode == "save" or mode == "folder",
    "mode must be open, save or folder")
assert(expected == "accept" or expected == "cancel",
    "expected must be accept or cancel")

hg.WindowSystemInit()

local window
local ok, err = xpcall(function()
    window = hg.NewWindow(640, 480)
    assert(window, "failed to create the window")
    hg.SetWindowTitle(window, "Native dialog check")
    run_check(window, mode, initial_path, expected)
end, debug.traceback)

if window then
    hg.DestroyWindow(window)
end
hg.WindowSystemShutdown()

if not ok then
    error(err, 0)
end
