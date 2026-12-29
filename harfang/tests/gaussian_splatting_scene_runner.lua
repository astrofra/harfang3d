-- Exercise the actual tutorial with native rendering. Run from the packaged app directory:
-- lua gaussian_splatting_scene_runner.lua MODULE_DIR TUTORIAL.lua CAPTURE_BASE
local module_dir, tutorial, capture = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.cpath = module_dir .. '/?.so;' .. module_dir .. '/?.dll;' .. package.cpath
local hg = require('harfang')
local frame, limit, loads, submissions, gui_frames = 0, 184, 0, 0, 0
local destroyed_context, destroyed_pipeline, gui_shutdown, shutdown = false, false, false, false
local original_open, original_frame = hg.IsWindowOpen, hg.Frame
local original_submit, original_load = hg.SubmitSceneToPipeline, hg.LoadGaussianSplatAssetFromAssets
local original_combo, original_check = hg.ImGuiCombo, hg.ImGuiCheckbox
local original_float, original_int, original_button = hg.ImGuiSliderFloat, hg.ImGuiSliderInt, hg.ImGuiButton
local scaled_frames, next_gui_view, resizes = 0, nil, 0
local persistent_context
local preview_counts = {}
local crossed_left, crossed_right, front, behind = false, false, false, false
local previous_cube_pos
local function points() return frame >= 48 and frame < 80 end
hg.WindowHasFocus = function() return false end -- deterministic camera, unaffected by test operator input
hg.TickClock = function() return hg.time_from_ms(100) end -- cover a full animation cycle independently of GPU speed
hg.LoadGaussianSplatAssetFromAssets = function(...)
    assert(frame == 0, 'Asset loading must stay outside the frame loop')
    loads = loads + 1
    return original_load(...)
end
hg.SubmitGaussianSplats = function() error('Scene tutorial must submit through the forward pipeline') end
hg.ImGuiCombo = function(label, selected, ...)
    original_combo(label, selected, ...)
    assert(label == 'Display')
    local value = points() and 1 or 0
    return selected ~= value, value
end
hg.ImGuiCheckbox = function(label, selected, ...)
    original_check(label, selected, ...)
    local values = {
        ['GS fog'] = not (frame >= 24 and frame < 32),
        ['Bounding-box culling'] = not (frame >= 16 and frame < 24),
        ['Opaque occluder'] = not (frame >= 8 and frame < 16),
        ['Animate occluder'] = frame >= 80 and not (frame >= 160 and frame < 168),
        ['Right plant enabled'] = not (frame >= 40 and frame < 48),
    }
    assert(values[label] ~= nil, label)
    return selected ~= values[label], values[label]
end
hg.ImGuiSliderFloat = function(label, selected, ...)
    original_float(label, selected, ...)
    local values = {
        ['Parent yaw'] = frame >= 24 and frame < 32 and 45 or 0,
        ['Half separation'] = frame >= 24 and frame < 32 and 0.3 or 1.2,
        ['Right opacity'] = frame >= 32 and frame < 40 and 0 or 1,
        ['Point radius'] = 2,
    }
    assert(values[label] ~= nil, label)
    return selected ~= values[label], values[label]
end
hg.ImGuiSliderInt = function(label, selected, ...)
    original_int(label, selected, ...)
    assert(label == 'Points per asset')
    local value = frame >= 56 and 10000 or 30000
    return selected ~= value, value
end
hg.ImGuiButton = function(label, ...)
    original_button(label, ...)
    return (label == 'Apply point budget' and frame == 64) or (label == 'Switch main point light' and (frame == 32 or frame == 40))
end
local original_gui_begin, original_gui_end = hg.ImGuiBeginFrame, hg.ImGuiEndFrame
hg.ImGuiBeginFrame = function(w, h, dt, mouse, keyboard, scale)
    assert(scale and scale.x > 0 and scale.y > 0)
    original_gui_begin(w, h, dt, mouse, keyboard, scale)
    local pos = hg.ImGuiGetMousePos()
    assert(math.abs(pos.x - mouse:X() * scale.x) <= 1 and math.abs(pos.y - (h - mouse:Y() * scale.y)) <= 1)
    scaled_frames = scaled_frames + 1
end
hg.ImGuiEndFrame = function(view)
    assert(view == next_gui_view, 'GUI must follow all forward passes')
    gui_frames = gui_frames + 1
    return original_gui_end(view)
end
hg.IsWindowOpen = function(win)
    assert(loads == 1, 'Three components must share one asset load')
    if frame == 84 then assert(hg.SetWindowClientSize(win, 960, 540)); resizes = resizes + 1 end
    if frame == 92 then assert(hg.SetWindowClientSize(win, 1280, 720)); resizes = resizes + 1 end
    return frame < limit and original_open(win)
end
hg.SubmitSceneToPipeline = function(first, scene, rect, view, pipeline, resources, context)
    local backend = package.config:sub(1, 1) == '\\' and 'Direct3D 11' or 'Metal'
    assert(hg.GetComputeCaps().renderer == backend)
    if persistent_context then assert(persistent_context == context) end
    persistent_context = context
    local left, right = scene:GetNode('Left plant'), scene:GetNode('Right plant')
    assert(left:GetGaussianSplat():GetModelRef() == right:GetGaussianSplat():GetModelRef())
    assert(left:GetGaussianSplat():GetModelRef() == scene:GetNode('Off-screen plant'):GetGaussianSplat():GetModelRef())
    assert(math.abs(left:GetTransform():GetRot().x) < 0.001, 'Houseplant is already upright after import')
    local cube_pos = scene:GetNode('Opaque occluder'):GetTransform():GetPos()
    if frame < 80 then
        local separation = frame >= 24 and frame < 32 and 0.3 or 1.2
        assert(math.abs(cube_pos.x - separation * math.sin(-math.pi / 2 - 0.45)) < 0.001 and
            math.abs(cube_pos.z - 0.8 * math.cos(-math.pi / 2 - 0.45)) < 0.001, 'Pause must freeze the animation phase')
    else
        if frame >= 160 and frame < 168 then
            assert(math.abs(cube_pos.x - previous_cube_pos.x) < 0.001 and math.abs(cube_pos.z - previous_cube_pos.z) < 0.001,
                'Pausing during motion must preserve the current position')
        elseif frame == 168 then
            assert(math.abs(cube_pos.x - previous_cube_pos.x) + math.abs(cube_pos.z - previous_cube_pos.z) > 0.01,
                'Resuming must restart cube motion')
        end
        crossed_left = crossed_left or (cube_pos.x < -1.15 and math.abs(cube_pos.z) < 0.2)
        crossed_right = crossed_right or (cube_pos.x > 1.15 and math.abs(cube_pos.z) < 0.2)
        front, behind = front or cube_pos.z < -0.7, behind or cube_pos.z > 0.7
    end
    previous_cube_pos = cube_pos
    if frame >= 24 and frame < 32 then
        local position = hg.GetT(left:GetTransform():GetWorld())
        assert(math.abs(position.z) > 0.1, 'Parent rotation must affect world transforms')
    end
    local next_view, passes = original_submit(first, scene, rect, view, pipeline, resources, context)
    assert(context.result.ok, context.result.message)
    local expected_light = frame >= 32 and frame < 40 and 'Stationary cool point' or 'Moving warm point'
    assert(context.main_point_light_name == expected_light, 'Point-light priority selection did not update')
    local candidates = frame >= 32 and frame < 48 and 2 or 3
    local culled = context.frustum_culling and 1 or 0
    assert(context.candidate_nodes == candidates and context.culled_nodes == culled)
    assert(context.retained_nodes == candidates - culled)
    assert(context.retained_splats == (candidates - culled) * 113648)
    local budget = frame < 64 and 30000 or 10000
    if points() then assert(context.preview_max_points == budget, 'Budget must change only on Apply') end
    local count = (candidates - culled) * (points() and budget or 113648)
    if points() then
        -- meshopt_simplifyPoints may return fewer samples than the requested budget.
        assert(context.result.count > 0 and context.result.count <= count)
        if preview_counts[budget] then assert(context.result.count == preview_counts[budget]) end
        preview_counts[budget] = context.result.count
    else
        assert(context.result.count == count, 'Unexpected native submitted count')
    end
    local opaque = hg.GetSceneForwardPipelinePassViewId(passes, hg.SFPP_Opaque)
    local transparent = hg.GetSceneForwardPipelinePassViewId(passes, hg.SFPP_Transparent)
    assert(context.result.draw_view == opaque + (points() and 1 or 2), 'Unexpected Gaussian view allocation')
    assert(transparent == context.result.draw_view + 1 and next_view == transparent + 1,
        'Gaussian stage must precede the transparent pass')
    next_gui_view = next_view
    submissions = submissions + 1
    return next_view, passes
end
-- Capture the left crossing before the 960px resize: at that width the
-- tutorial's fixed-width GUI covers the cube, so its pixels cannot be checked.
local captures = {[7] = 'native', [15] = 'unoccluded', [23] = 'unculled', [55] = 'points', [71] = 'points-reduced',
    [83] = 'cube-left', [130] = 'cube-right'}
hg.Frame = function(...)
    if captures[frame] then hg.RequestScreenShot(hg.InvalidFrameBufferHandle, capture .. '-' .. captures[frame]) end
    frame = frame + 1
    if frame % 10 == 0 then collectgarbage('collect') end
    return original_frame(...)
end
local original_context, original_pipeline = hg.DestroySceneGaussianSplatRenderContext, hg.DestroyForwardPipeline
hg.DestroySceneGaussianSplatRenderContext = function(...)
    assert(not shutdown)
    destroyed_context = true
    return original_context(...)
end
hg.DestroyForwardPipeline = function(...)
    assert(not shutdown)
    destroyed_pipeline = true
    return original_pipeline(...)
end
local original_gui_shutdown, original_shutdown = hg.ImGuiShutdown, hg.RenderShutdown
hg.ImGuiShutdown = function(...) gui_shutdown = true; return original_gui_shutdown(...) end
hg.RenderShutdown = function(...)
    original_shutdown(...)
    shutdown = true
end
dofile(tutorial)
assert(frame == limit and submissions == limit and gui_frames == limit and scaled_frames == limit and resizes == 2)
assert(destroyed_context and destroyed_pipeline and gui_shutdown and shutdown, 'Incomplete cleanup')
assert(preview_counts[10000] < preview_counts[30000], 'Applying a smaller budget must reduce preview geometry')
assert(crossed_left and crossed_right and front and behind, 'Cube must cross both plants, in front and behind')
local pictures = {}
for _, name in pairs(captures) do
    local picture = hg.Picture()
    assert(hg.LoadTGA(picture, capture .. '-' .. name .. '.tga'), 'Missing capture: ' .. name)
    assert(hg.SavePNG(picture, capture .. '-' .. name .. '.png'))
    pictures[name] = picture
    local green, blue = 0, 0
    local w, h = picture:GetWidth(), picture:GetHeight()
    -- Exclude GUI pixels. The two plants and blue occluder must be rendered.
    for y = math.floor(h * 0.2), math.floor(h * 0.9), 4 do
        for x = math.floor(w * 0.3), math.floor(w * 0.85), 4 do
            local p = picture:GetPixelRGBA(x, y)
            if p.g > p.r * 1.1 and p.g > p.b * 1.1 and p.g > 0.12 then green = green + 1 end
            if p.b > p.r * 1.5 and p.b > p.g * 1.3 and p.b > 0.3 then blue = blue + 1 end
        end
    end
    assert(green > 100, 'Missing plant pixels: ' .. name)
    if name ~= 'unoccluded' then assert(blue > 100, 'Missing opaque occluder: ' .. name) end
    print(string.format('PASS scene capture %s: green=%d blue=%d', name, green, blue))
end
-- Culling removes only the distant node; foreground pixels must remain identical.
local a, b, uncovered = pictures.native, pictures.unculled, pictures.unoccluded
local revealed = 0
for y = 0, a:GetHeight() - 1, 4 do
    for x = math.max(400, math.floor(a:GetWidth() * 0.3)), a:GetWidth() - 1, 4 do
        local p, q, r = a:GetPixelRGBA(x, y), b:GetPixelRGBA(x, y), uncovered:GetPixelRGBA(x, y)
        assert(math.abs(p.r-q.r) < 0.005 and math.abs(p.g-q.g) < 0.005 and math.abs(p.b-q.b) < 0.005,
            'Bounding-box culling changed foreground pixels')
        -- The moving warm light can turn formerly green leaves yellow.
        if p.b > p.g * 1.3 and r.g > r.b * 1.1 and r.g > 0.12 then revealed = revealed + 1 end
    end
end
assert(revealed > 20, 'Removing the opaque mesh must reveal plant pixels')
print('PASS scene tutorial: shared asset, parent transforms, culling, opacity/enabled, mesh depth, animated cube/pause, fog toggle, light priority, native/points, explicit budget, resize, Retina and cleanup')
