-- Run from the repository root with a matching HARFANG Lua module and compiled core/.
-- lua harfang/tests/aaa_calibration.lua ASSETS OUTPUT [verify|fit] [REFERENCE_CSV]
local hg = require("harfang")
local assets, output, mode = assert(arg[1], "Missing asset root"), assert(arg[2], "Missing output directory"), arg[3] or "verify"
local reference = arg[4] or "specifications/FORWARD_AAA_COLOR_CALIBRATION_MEASUREMENTS.csv"
assert(mode == "fit" or mode == "verify", "Expected verify or fit")
assert(hg.IsDir(output) or hg.MkDir(output), "Cannot create output directory")
local function path(name) return output .. "/" .. name end
local width, height, last_frame = 768, 576, 15
local patches = {}
do
    local file = assert(io.open(reference, "r"))
    assert(file:read("l"):match("^patch,input_r,input_g,input_b,forward_r,forward_g,forward_b,aaa_r,aaa_g,aaa_b,linear_r,linear_g,linear_b,"))
    for line in file:lines() do
        local row = {}
        for field in line:gmatch("[^,]+") do row[#row + 1] = assert(tonumber(field)) end
        assert(#row == 22 and row[1] == #patches + 1, "Invalid or missing reference patch")
        if row[1] <= 32 then
            assert(row[2] == row[3] and row[3] == row[4] and (row[1] == 1 or row[2] > patches[#patches][2]), "Invalid grayscale ramp")
        end
        patches[#patches + 1] = row
    end
    file:close()
    assert(#patches == 48, "Expected 48 reference patches")
end

local function weight(x) return x >= 0.08 and x <= 0.50 and 4 or 1 end

-- Score the shader formula on the CPU. Only the winning settings need a GPU render.
local function fit(target, vary_gamma)
    local function score(e, g)
        local sum, total = 0, 0
        for i = 1, 32 do
            local x = patches[i][2]
            local y = 255 * math.min(1, (x * e / (1 + x / e)) ^ (1 / g))
            sum, total = sum + weight(x) * (y - target[i][1])^2, total + weight(x)
        end
        return math.sqrt(sum / total)
    end
    local lo, hi = vary_gamma and 1800 or 2200, vary_gamma and 2600 or 2200
    local best_e, best_g, best = 0, 0, math.huge
    local function search(e0, e1, g0, g1, step)
        for e = e0, e1, step do
            for g = g0, g1, step do
                local err = score(e / 1000, g / 1000)
                if err < best then best_e, best_g, best = e, g, err end
            end
        end
    end
    search(500, 2000, lo, hi, 10)
    search(math.max(500, best_e - 10), math.min(2000, best_e + 10),
           math.max(lo, best_g - 10), math.min(hi, best_g + 10), 1)
    if best_e == 500 or best_e == 2000 or (vary_gamma and (best_g == lo or best_g == hi)) then
        io.stderr:write("Warning: minimum on a search boundary\n")
    end
    return best_e / 1000, best_g / 1000
end

local function create_chart(res)
    local scene = hg.Scene()
    local function texture(name) return hg.LoadTextureFromAssets("core/pbr/" .. name, 0, res) end
    scene:SetProbe(texture("probe.hdr.irradiance"), texture("probe.hdr.radiance"), texture("brdf.dds"))
    local pos = hg.TranslationMat4(hg.Vec3(0, 0, -6.01))
    scene:SetCurrentCamera(hg.CreateCamera(scene, pos, 0.01, 100, 2 * math.atan(0.5)))
    local box = res:AddModel("patch", hg.CreateCubeModel(hg.VertexLayoutPosFloatNormUInt8(), 0.94, 0.94, 0.02))
    local shader = hg.LoadPipelineProgramRefFromAssets("core/shader/pbr.hps", res, hg.GetForwardPipelineInfo())
    for i, patch in ipairs(patches) do
        local m = hg.CreateMaterial(shader)
        hg.SetMaterialValue(m, "uBaseOpacityColor", hg.Vec4(0, 0, 0, 1))
        hg.SetMaterialValue(m, "uOcclusionRoughnessMetalnessColor", hg.Vec4(0, 0.5, 0, 1))
        hg.SetMaterialValue(m, "uSelfColor", hg.Vec4(patch[2], patch[3], patch[4], 1))
        hg.UpdateMaterialPipelineProgramVariant(m, res)
        local center = hg.Vec3((i - 1) % 8 - 3.5, 2.5 - math.floor((i - 1) / 8), 0)
        hg.CreateObject(scene, hg.TranslationMat4(center), box, {m})
    end
    return scene
end

local function sample(image, i)
    local x, y = 48 + ((i - 1) % 8) * 96, 48 + math.floor((i - 1) / 8) * 96
    local channels, rgb = {{}, {}, {}}, {}
    for yy = y - 8, y + 7 do
        for xx = x - 8, x + 7 do
            local pixel = image:GetPixelRGBA(xx, yy)
            for k, v in ipairs({pixel.r, pixel.g, pixel.b}) do
                table.insert(channels[k], math.floor(255 * v + 0.5))
            end
        end
    end
    for k, channel in ipairs(channels) do
        table.sort(channel)
        assert(channel[256] - channel[1] <= 1, "Nonuniform patch " .. i)
        rgb[k] = (channel[128] + channel[129]) * 0.5
    end
    return rgb
end

local function difference(a, b)
    local diff = hg.Picture(width, height, hg.PF_RGB24)
    for y = 0, height - 1 do
        for x = 0, width - 1 do
            local p, q = a:GetPixelRGBA(x, y), b:GetPixelRGBA(x, y)
            diff:SetPixelRGBA(x, y, hg.Color(math.abs(p.r - q.r), math.abs(p.g - q.g), math.abs(p.b - q.b), 1))
        end
    end
    return diff
end

local function run(window)
    hg.RenderReset(width, height, 0)
    hg.Frame()
    assert(hg.AddAssetsFolder(assets))
    local metadata = assert(io.open(path("run.txt"), "w"))
    metadata:write("build=", hg.GetBuildSHA(), "\nbackend=", hg.GetRendererName(hg.GetRendererType()), "\nmode=", mode,
        "\nreference=", reference, "\nassets=", assets, "\n")
    metadata:close()
    local res, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
    local scene = create_chart(res)
    local rect = hg.IntRect(0, 0, width, height)
    local fb = hg.CreateFrameBuffer(width, height, hg.TF_RGBA8, hg.TF_D24, 0, "chart")
    local target = res:AddTexture("chart", hg.GetColorTexture(fb))
    local readback = hg.CreateTexture(width, height, "readback", hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA8)
    local report = assert(io.open(path("measurements.csv"), "w"))
    report:write("run,exposure,gamma,frame,patch,r,g,b\n")
    local summary = assert(io.open(path("summary.csv"), "w"))
    summary:write("run,exposure,gamma,gray_rmse,color_mae,max_error,clipped_patches\n")
    local forward, baseline, failed = nil, nil, false

    local function measure(name, exposure, gamma)
        local image = hg.Picture(width, height, hg.PF_RGBA32)
        local config, aaa = hg.ForwardPipelineAAAConfig()
        assert(config.tone_mapping_operator == hg.FPAAATM_Reinhard and hg.FPAAATM_Linear ~= nil, "Rebuild the HARFANG bindings")
        config.temporal_aa_weight, config.motion_blur, config.bloom_intensity = 1, 0, 0
        config.exposure, config.gamma = exposure, gamma
        if name == "linear" then config.tone_mapping_operator = hg.FPAAATM_Linear end
        if name == "copy" then config.use_tonemapping = false end
        if name ~= "forward" then
            aaa = hg.CreateForwardPipelineAAAFromAssets("core", config, hg.BR_Half, hg.BR_Half)
            assert(hg.IsValid(aaa), "Incomplete AAA assets")
        end
        for frame = 0, last_frame do
            scene:Update(0)
            local view
            if aaa then
                view = hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, res, aaa, config, frame, fb.handle)
            else
                view = hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, res, fb.handle)
            end
            local ready
            if frame == last_frame then ready = hg.CaptureTexture(view, res, target, readback, image) end
            local current = hg.Frame()
            hg.UpdateWindow(window)
            if ready then
                for _ = 1, 32 do
                    if current >= ready then break end
                    current = hg.Frame()
                    hg.UpdateWindow(window)
                end
                assert(current >= ready, "Readback timeout")
            end
        end
        if aaa then hg.DestroyForwardPipelineAAA(aaa) end
        assert(hg.SavePNG(image, path(name .. ".png")))
        if baseline then assert(hg.SavePNG(difference(image, baseline), path(name .. "-diff.png"))) end
        local values, sum, total, color, maximum, clipped = {}, 0, 0, 0, 0, 0
        local ref_offset = ({forward = 4, aaa = 7, linear = 10})[name]
        for i, row in ipairs(patches) do
            local rgb = sample(image, i)
            values[i] = rgb
            report:write(table.concat({name, exposure, gamma, last_frame, i, table.unpack(rgb)}, ",") .. "\n")
            if math.max(table.unpack(rgb)) == 255 then clipped = clipped + 1 end
            for c = 1, 3 do
                local delta = forward and math.abs(rgb[c] - forward[i][c]) or 0
                if i <= 44 then maximum = math.max(maximum, delta) end
                if i <= 32 and c == 1 then
                    local w = weight(row[2])
                    sum, total = sum + w * delta^2, total + w
                elseif i >= 33 and i <= 40 then color = color + delta end
                local expected = ref_offset and row[ref_offset + c]
                if name == "copy" then expected = math.min(1, row[1 + c]) * 255 end
                if expected and math.abs(rgb[c] - expected) > 1 then
                    io.stderr:write(string.format("%s patch %d channel %d: got %g, expected %g\n", name, i, c, rgb[c], expected))
                    failed = true
                end
            end
        end
        local line = string.format("%s,%.6f,%.3f,%.4f,%.4f,%.1f,%d", name, exposure, gamma, math.sqrt(sum / total), color / 24, maximum, clipped)
        print(line)
        summary:write(line .. "\n")
        if name == "forward" then forward, baseline = values, image end
        if name == "linear" or name == "forward" then
            for i = 1, 32 do
                local v = values[i]
                if v[1] ~= v[2] or v[2] ~= v[3] or (i > 1 and v[1] < values[i - 1][1]) then failed = true end
            end
        end
        if name == "linear" and maximum > 1 then failed = true end
    end

    measure("forward", 1, 2.2)
    measure("aaa", 1, 2.2)
    measure("linear", 1, 2.2)
    measure("copy", 1, 2.2)
    if mode == "fit" and not failed then
        measure("anchor", (1 + math.sqrt(1 + 4 * 0.18)) / 2, 2.2)
        measure("fixed", fit(forward, false))
        measure("joint", fit(forward, true))
    end
    report:close()
    summary:close()
    hg.DestroyFrameBuffer(fb)
    hg.DestroyTexture(readback)
    hg.DestroyForwardPipeline(pipeline)
    assert(not failed, "Color response outside the one-code tolerance")
end

hg.WindowSystemInit()
local win = assert(hg.RenderInit("Forward color calibration", width, height, 0))
local ok, err = xpcall(run, debug.traceback, win)
collectgarbage()
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
if not ok then error(err) end
