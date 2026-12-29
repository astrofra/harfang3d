-- Compare the original twelve spheres with their OpenPBR counterparts.
-- Space switches shaders, A switches forward/AAA, Escape quits.
-- lua scene_openpbr.lua [compiled_assets] [capture_directory]
local hg = require("harfang")
local assets, output = (arg and arg[1]) or "resources_compiled", arg and arg[2]
local width, height = 1200, 900
local rect = hg.IntRect(0, 0, width, height)
local has_aaa_curve = hg.FPAAATM_Linear ~= nil

local function run(win)
    assert(hg.AddAssetsFolder(assets), "Missing compiled assets in " .. assets)
    assert(hg.IsAssetFile("core/shader/openpbr.hps"), "Compile the tutorial resources with the OpenPBR shader")
    assert(not output or has_aaa_curve, "Capturing AAA requires a Lua module with the linear display curve")
    local resources = hg.PipelineResources()
    local pipeline = hg.CreateForwardPipeline()
    local function load(file)
        local scene = hg.Scene()
        assert(hg.LoadSceneFromAssets(file, scene, resources, hg.GetForwardPipelineInfo()), "Cannot load " .. file)
        assert(scene:GetCurrentCamera():IsValid(), "Missing camera in " .. file)
        return scene
    end
    -- Share meshes and textures, keeping each scene's material bindings intact.
    local scenes = {OpenPBR = load("materials/materials_openpbr.scn"), PBR = load("materials/materials.scn")}

    local config, aaa
    if has_aaa_curve then
        config = hg.ForwardPipelineAAAConfig()
        config.tone_mapping_operator, config.exposure, config.gamma = hg.FPAAATM_Linear, 1, 2.2
        config.bloom_intensity, config.motion_blur, config.sharpen = 0, 0, 0
        config.temporal_aa_weight, config.sample_count = 0.1, 2
    end
    local function reset(advanced)
        -- Start a new temporal history when the material or render path changes.
        if aaa then hg.DestroyForwardPipelineAAA(aaa) end
        aaa = nil
        if advanced then
            aaa = hg.CreateForwardPipelineAAAFromAssets("core", config, hg.BR_Half, hg.BR_Half)
            assert(hg.IsValid(aaa), "Incomplete AAA assets")
        end
    end
    local function submit(name, frame, ...)
        local scene = scenes[name]
        scene:Update(0)
        if aaa then
            return hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, resources, aaa, config, frame, ...)
        end
        return hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, resources, ...)
    end

    if output then
        assert(hg.IsDir(output) or hg.MkDir(output), "Cannot create " .. output)
        print("Sphere grid", hg.GetBuildSHA(), hg.GetRendererName(hg.GetRendererType()))
        local color = hg.CreateTexture(width, height, "grid-color", hg.TF_RenderTarget, hg.TF_RGBA8)
        local depth = hg.CreateTexture(width, height, "grid-depth", hg.TF_RenderTarget, hg.TF_D24)
        local fb = hg.CreateFrameBuffer(color, depth, "grid")
        local target = resources:AddTexture("grid-color", color)
        local readback = hg.CreateTexture(width, height, "readback", hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA8)
        local picture = hg.Picture(width, height, hg.PF_RGBA32)
        -- Read RGB only, so the document background cannot blend the mirror sphere again.
        local function save(file, left, top, w, h)
            local rgb = hg.Picture(w, h, hg.PF_RGB24)
            for y = 0, h - 1 do
                for x = 0, w - 1 do rgb:SetPixelRGBA(x, y, picture:GetPixelRGBA(left + x, top + y)) end
            end
            assert(hg.SavePNG(rgb, file), "Cannot write " .. file)
            print("Saved " .. file)
        end
        local function capture(name, mode)
            reset(mode == "aaa")
            local ready, current
            for i = 0, 127 do
                local view = submit(name, i, fb.handle)
                if i == 127 then ready = hg.CaptureTexture(view, resources, target, readback, picture) end
                current = hg.Frame()
                hg.UpdateWindow(win)
            end
            for _ = 1, 32 do
                if current >= ready then break end
                current = hg.Frame()
                hg.UpdateWindow(win)
            end
            assert(current >= ready, "Readback timeout")
            local prefix = output .. "/grid-" .. name:lower() .. "-" .. mode
            save(prefix .. ".png", 0, 0, width, height)
            if mode == "forward" then
                save(prefix .. "-detail.png", 340, 580, 520, 260) -- Concrete and wood, pixel for pixel.
            end
        end
        for _, mode in ipairs({"forward", "aaa"}) do
            capture("PBR", mode)
            capture("OpenPBR", mode)
        end
        hg.DestroyFrameBuffer(fb)
        hg.DestroyTexture(depth)
        hg.DestroyTexture(readback)
    else
        local keyboard = hg.Keyboard()
        local name, advanced, frame = "OpenPBR", false, 0
        local controls = has_aaa_curve and "A: render path" or "AAA requires an updated Lua module"
        local function select_view()
            reset(advanced)
            frame = 0
            hg.SetWindowTitle(win, name .. (advanced and " / AAA" or " / Forward") ..
                "    |    Space: shader    " .. controls .. "    Esc: quit")
        end
        select_view()
        while hg.IsWindowOpen(win) do
            keyboard:Update()
            if keyboard:Down(hg.K_Escape) then break end
            if keyboard:Pressed(hg.K_Space) then
                name = name == "PBR" and "OpenPBR" or "PBR"
                select_view()
            end
            if has_aaa_curve and keyboard:Pressed(hg.K_A) then
                advanced = not advanced
                select_view()
            end
            submit(name, frame)
            frame = frame + 1
            hg.Frame()
            hg.UpdateWindow(win)
        end
    end
    if aaa then hg.DestroyForwardPipelineAAA(aaa) end
    hg.DestroyForwardPipeline(pipeline)
    resources:DestroyAll()
end

hg.InputInit()
hg.WindowSystemInit()
local win = assert(hg.RenderInit("Material comparison", width, height, output and 0 or hg.RF_VSync))
hg.RenderReset(width, height, output and 0 or hg.RF_VSync)
hg.Frame()
local ok, err = xpcall(run, debug.traceback, win)
collectgarbage()
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
hg.InputShutdown()
if not ok then error(err) end
