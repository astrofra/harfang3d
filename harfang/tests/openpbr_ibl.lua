-- Lua 5.4. See specifications/ROADMAP_OPENPBR_SHADER.md for the Cycles and assetc steps.
-- lua harfang/tests/openpbr_ibl.lua ASSETS CYCLES_REFERENCES OUTPUT [SHADER_OVERLAY] [--check]
local hg = require("harfang")
local assets, refs, out, overlay = assert(arg[1]), assert(arg[2]), assert(arg[3]), arg[4]
local check = arg[#arg] == "--check"
if overlay == "--check" then overlay = nil end
local width, height = 600, 450
local rect = hg.IntRect(0, 0, width, height)
assert(hg.IsDir(out) or hg.MkDir(out))
local function read(path)
    local f = assert(io.open(path, "rb"))
    local bytes = f:read("a")
    f:close()
    return bytes
end

-- Extract each level of assetc's uncompressed RGBA16F DDS into a one-level cube.
-- The production shader can then sample a specific level without any debug uniforms.
local function levels(res, root, probe, expected)
    local bytes = read(root .. "/core/pbr/" .. probe .. ".hdr.radiance")
    local function field(i) return string.unpack("<I4", bytes, i + 1) end
    local side, count = field(16), field(28)
    assert(side == expected and count == math.min(9, 1 + math.log(side, 2)), "Unexpected cmft mip chain")
    assert(bytes:sub(1, 4) == "DDS " and field(4) == 124 and field(12) == side and
        field(84) == 113 and field(112) & 0xfe00 == 0xfe00, "Expected a square RGBA16F DDS cubemap")
    local stride = (#bytes - 128) // 6
    local mips, offset = {}, 0
    for level = 0, count - 1 do
        local size = math.max(1, side >> level)
        local n = size * size * 8
        local path = out .. "/" .. probe .. "-level-" .. level .. ".dds"
        local file = assert(io.open(path, "wb"))
        file:write(bytes:sub(1, 8), string.pack("<I4I4I4I4I4I4", field(8) & ~0x20000, size, size, size * 8, 0, 1),
                   bytes:sub(33, 108), string.pack("<I4", field(108) & ~0x400000), bytes:sub(113, 128))
        for face = 0, 5 do
            local start = 128 + face * stride + offset
            file:write(bytes:sub(start + 1, start + n))
        end
        file:close()
        local texture, info = hg.LoadTextureFromFile(path, 0)
        assert(info.cubeMap and info.numMips == 1 and info.width == size, "Invalid level " .. level)
        mips[level] = res:AddTexture(path, texture)
        offset = offset + n
    end
    assert(offset == stride and count > 1, "Invalid DDS mip chain")
    return mips
end

-- Reuse the header of the 1x1 RGBA16F mip extracted from the tutorial probe.
local function constant_cube(res, name, half)
    local header = read(out .. "/probe-level-8.dds"):sub(1, 128)
    assert(string.unpack("<I4", header, 17) == 1, "Expected a 1x1 cube")
    local path = out .. "/" .. name .. ".dds"
    local file = assert(io.open(path, "wb"))
    file:write(header, string.rep(string.pack("<I2I2I2I2", half, half, half, 0x3c00), 6))
    file:close()
    local texture, info = hg.LoadTextureFromFile(path, 0)
    assert(info.cubeMap and info.numMips == 1 and info.width == 1)
    return res:AddTexture(path, texture)
end

local function scene_for(res, sphere, program, roughness, configure)
    local scene = hg.Scene()
    scene.environment.ambient = hg.Color.Black
    scene.canvas.color = hg.Color.Black
    scene:SetCurrentCamera(hg.CreateCamera(scene, hg.TranslationMat4(hg.Vec3(0, 0, -6.5)), .01, 1000, math.rad(30)))
    for i, r in ipairs(roughness) do
        local m = hg.CreateMaterial(program)
        hg.SetMaterialValue(m, "uOpenPBRBaseColor", hg.Vec4(.6, .6, .6, 1))
        hg.SetMaterialValue(m, "uOpenPBRBase", hg.Vec4(1, 0, 1, 1))
        hg.SetMaterialValue(m, "uOpenPBRSpecular", hg.Vec4(1, r, 1.5, 0))
        if configure then configure(m, i, r) end
        hg.UpdateMaterialPipelineProgramVariant(m, res)
        local pos = hg.Vec3((i - 1) % 4 - 1.5, 1 - (i - 1) // 4, 0)
        hg.CreateObject(scene, hg.TransformationMat4(pos, hg.Vec3.Zero, hg.Vec3(.9, .9, .9)), sphere, {m})
    end
    return scene
end

local function save(image, file)
    local rgb = hg.Picture(width, height, hg.PF_RGB24)
    for y = 0, height - 1 do
        for x = 0, width - 1 do
            local p = image:GetPixelRGBA(x, y)
            rgb:SetPixelRGBA(x, y, hg.Color(math.min(1, p.r), math.min(1, p.g), math.min(1, p.b), 1))
        end
    end
    assert(hg.SavePNG(rgb, out .. "/" .. file .. ".png"))
end

-- Use scene-linear luminance, including highlights above 1. PNGs are for inspection only.
local function luminance(r, g, b)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
end

local function forward(pic, x, y)
    local p = pic:GetPixelRGBA(x, y)
    return luminance(p.r ^ 2.2, p.g ^ 2.2, p.b ^ 2.2)
end

local function reference(name)
    local pfm = read(refs .. "/" .. name .. ".pfm")
    local header = ("PF\n%d %d\n-1.0\n"):format(width, height)
    assert(pfm:sub(1, #header) == header and #pfm == #header + width * height * 12, "Invalid reference " .. name)
    return function(x, y)
        return luminance(string.unpack("<fff", pfm, #header + 1 + ((height - 1 - y) * width + x) * 12))
    end
end

local function center(index)
    local pitch = 0.5 * height / math.tan(math.rad(15)) / 6.5
    return math.floor(width / 2 + ((index-1) % 4 - 1.5) * pitch), math.floor(height / 2 + ((index-1) // 4 - 1) * pitch)
end

-- Cache the dot products needed to score a trilinear sample a + t*(b-a)
-- against Cycles. Each iteration then costs O(1) per sphere, without a GPU stall.
local function measure(index, roughness, ref, single, compensated, pics, side, anchor)
    local s = {roughness = roughness, side = side, last = #pics, count = 0, sum = 0, sq = 0}
    local oldLod = math.min(s.last, roughness * 10)
    local oldDelta, gpuDelta = 0, 0
    for l = 0, #pics do
        s[l] = {sum = 0, sq = 0, cross = 0, next = 0, gpu = 0}
    end
    local cx, cy = center(index)
    local gpuSum, gpuSq, gpuCross = 0, 0, 0
    local total, residual = 0, 0
    -- Stay clear of silhouette coverage and different rasterisation filters.
    for dy = -50, 50 do
        for dx = -50, 50 do
            if dx*dx + dy*dy <= 2500 then
                local x, y = cx + dx, cy + dy
                local target, gpu = ref(x, y), forward(single, x, y)
                local value = forward(compensated, x, y)
                total, residual = total + value, residual + (value - target)^2
                s.count = s.count + 1
                s.sum, s.sq = s.sum + target, s.sq + target * target
                gpuSum, gpuSq, gpuCross = gpuSum + gpu, gpuSq + gpu * gpu, gpuCross + gpu * target
                local previous, old = nil, 0
                for l = 0, #pics do
                    local p, a = s[l], forward(pics[l], x, y)
                    p.sum, p.sq = p.sum + a, p.sq + a*a
                    p.cross, p.gpu = p.cross + a*target, p.gpu + a*gpu
                    if previous then s[l-1].next = s[l-1].next + previous*a end
                    if anchor then old = old + a * math.max(0, 1 - math.abs(l - oldLod)) end
                    previous = a
                end
                -- Compare identical pixels of the same HDR baked at different sizes.
                if anchor then
                    local key = y * width + x
                    if side == 256 then anchor.old[key], anchor.gpu[key] = old, gpu end
                    oldDelta = oldDelta + (old - anchor.old[key])^2
                    gpuDelta = gpuDelta + (gpu - anchor.gpu[key])^2
                end
            end
        end
    end
    assert(s.sum > 0, "Empty Cycles reference")
    assert(gpuSum > 0 and total > 0, ("Empty GPU disk at %dpx, roughness %.3f, last stored mip %d")
        :format(side, roughness, s.last))
    s.gpuSum, s.gpuSq, s.gpuCross = gpuSum, gpuSq, gpuCross
    s.compensatedSum, s.compensatedRMSE = total, math.sqrt(residual / s.count)
    if anchor then s.oldDelta, s.gpuDelta = math.sqrt(oldDelta/s.count), math.sqrt(gpuDelta/s.count) end
    return s
end

-- Remove one overall gain per disk to fit the spread independently of
-- split-sum energy loss. The second metric keeps the absolute HDR intensity.
local function errors(s, sum, sq, cross)
    local gain = s.sum / sum
    local shape = (sq * gain * gain - 2 * gain * cross + s.sq) / s.sq
    local linear = (sq - 2 * cross + s.sq) / s.count
    return math.sqrt(math.max(0, shape)), math.sqrt(math.max(0, linear))
end

local function score(s, lod)
    local level = math.min(math.floor(lod), s.last - 1)
    local t = math.min(lod - level, 1)
    local u = 1 - t
    local a, b = s[level], s[level + 1]
    local sq = u*u*a.sq + 2*u*t*a.next + t*t*b.sq
    local shape, linear = errors(s, u*a.sum + t*b.sum, sq, u*a.cross + t*b.cross)
    local residual = math.max(0, sq - 2*(u*a.gpu + t*b.gpu) + s.gpuSq) / s.gpuSq
    return shape, linear, math.sqrt(residual)
end

local function lod_for(s, bias, slope, small, large)
    local ratio = math.min(1, 256 / s.side)
    local correction = (small or 0) * (8 - s.last) + (large or 0) * (1 - ratio*ratio)
    local lod = s.last - bias + slope * math.log(math.max(s.roughness, .0001), 2)
    return math.min(s.last, math.max(0, lod + correction))
end

-- Optimize distance from the last mip. A smaller cube reaches the same texel
-- footprint one level earlier each time its face resolution is halved.
local function fit(samples)
    local bias, slope, best = 1, 1.5, math.huge
    for _, step in ipairs({.1, .01, .001}) do
        local x, y = bias, slope
        for i = -10, 10 do
            for j = -10, 10 do
                local a, b = x + step*i, y + step*j
                if a >= 0 and b > 0 then
                    local loss = 0
                    for _, s in ipairs(samples) do
                        local e = score(s, lod_for(s, a, b))
                        loss = loss + e*e
                    end
                    if loss < best then best, bias, slope = loss, a, b end
                end
            end
        end
        print(("fit step %.3f, bias %.3f, slope %.3f, shape RMS %.6f"):format(step, bias, slope, math.sqrt(best / #samples)))
    end
    return bias, slope
end

-- The two size terms apply on disjoint ranges. Keep their precision coarse.
local function fit_size(groups, bias, slope)
    local best, coefficient = math.huge, 0
    for i = 0, 10 do
        local loss, k = 0, i / 10
        for _, samples in ipairs(groups) do
            for _, s in ipairs(samples) do
                local e = score(s, lod_for(s, bias, slope, k, k))
                loss = loss + e*e
            end
        end
        if loss < best then best, coefficient = loss, k end
    end
    return coefficient
end

local function report(csv, name, samples, bias, slope, small, large)
    local totals = {0, 0, 0, 0, 0, 0, 0, 0, 0}
    for _, s in ipairs(samples) do
        -- An unconstrained per-disk optimum for diagnosis only. A mirror must stay at mip 0.
        local best, bestShape = 0, math.huge
        for i = 0, s.last * 64 do
            local shape = score(s, i / 64)
            if shape < bestShape then best, bestShape = i / 64, shape end
        end
        local lod, fitted = math.min(s.last, s.roughness * 10), lod_for(s, bias, slope, small, large)
        local old, lin = score(s, lod)
        local shape, linear, delta = score(s, fitted)
        local gpu, gpuLin = errors(s, s.gpuSum, s.gpuSq, s.gpuCross)
        local row = {old, shape, gpu, lin, linear, gpuLin, delta, s.oldDelta, s.gpuDelta}
        csv:write(("%s,%.3f,%d,%d,%.2f,%.3f,%.3f"):format(name, s.roughness, s.side, s.last, lod, best, fitted))
        for i = 1, #totals do
            local v = row[i]
            if v then totals[i] = totals[i] + v*v end
            csv:write(v and (",%.6f"):format(v) or ",")
        end
        csv:write("\n")
    end
    for i, v in ipairs(totals) do totals[i] = math.sqrt(v/#samples) end
    print(("summary %s, shape %.5f -> %.5f, linear RMSE %.5f -> %.5f, GPU vs fit %.5f")
        :format(name, totals[1], totals[3], totals[4], totals[6], totals[7]))
    if samples[1].oldDelta then
        print(("vs 256px %s, linear RMSE %.5f -> %.5f"):format(name, totals[8], totals[9]))
    end
    return totals[3] < totals[1] and totals[6] < totals[4] and totals[7] < .02 and totals[9] <= totals[8]
end

local function report_energy(csv, name, samples)
    local before, after = 0, 0
    for _, s in ipairs(samples) do
        local _, single = errors(s, s.gpuSum, s.gpuSq, s.gpuCross)
        before, after = before + single^2, after + s.compensatedRMSE^2
        csv:write(("%s,%.3f,%d,%.6f,%.6f,%.6f,%.6f,%.6f\n"):format(name, s.roughness, s.side,
            s.sum/s.count, s.gpuSum/s.count, s.compensatedSum/s.count, single, s.compensatedRMSE))
    end
    print(("energy %s, linear RMSE %.5f -> %.5f"):format(name, math.sqrt(before/#samples), math.sqrt(after/#samples)))
    return after < before
end

local function furnace(res, sphere, program, brdf, capture)
    -- An achromatic half-unit environment leaves headroom for excess energy in AAA.
    local grey = constant_cube(res, "furnace", 0x3800)
    local values = {0, .3, .8, 1, 0, .3, .8, 1, 0, .3, .8, 1}
    local white = scene_for(res, sphere, program, values, function(m, i, r)
        local metalness = i <= 4 and 1 or i <= 8 and 0 or .5
        hg.SetMaterialValue(m, "uOpenPBRBaseColor", hg.Vec4(1, 1, 1, 1))
        hg.SetMaterialValue(m, "uOpenPBRBase", hg.Vec4(1, r, metalness, 1))
    end)
    -- Separate the black controls so they cannot darken the white furnace through SSR or SSGI.
    local off = scene_for(res, sphere, program, values, function(m, i, r)
        if i <= 6 then
            hg.SetMaterialValue(m, "uOpenPBRSpecular", hg.Vec4(0, r, 1.5, 0))
        else
            hg.SetMaterialValue(m, "uOpenPBRBase", hg.Vec4(1, 0, 1, 0))
        end
    end)
    local passed = true
    local function verify(scene, label, expected)
        scene:SetProbe(grey, grey, brdf)
        for _, path in ipairs({"forward", "aaa"}) do
            local pic, peak = capture(scene, path == "aaa"), 0
            save(pic, label .. "-" .. path)
            for i = 1, #values do
                local x, y = center(i)
                for _, dx in ipairs({-36, 0, 36}) do
                    local p = pic:GetPixelRGBA(x + dx, y)
                    for _, v in ipairs({p.r, p.g, p.b}) do
                        local delta = math.abs(v^2.2 * 2 - expected)
                        assert(delta == delta, "Non-finite furnace response")
                        peak = math.max(peak, delta)
                    end
                end
            end
            print(("%s %s, maximum normalized error %.6f"):format(label, path, peak))
            passed = passed and peak <= .02
        end
    end
    verify(white, "furnace", 1)
    verify(off, "off", 0)

    -- F82 tint changes the average Fresnel of later bounces. At normal incidence
    -- the polished white metal stays neutral, even with a saturated edge tint.
    local tints = {hg.Vec4(1, .5, 0, 1), hg.Vec4(0, 1, .5, 1), hg.Vec4(.5, 0, 1, 1)}
    local tinted = scene_for(res, sphere, program, values, function(m, i)
        hg.SetMaterialValue(m, "uOpenPBRBaseColor", hg.Vec4(1, 1, 1, 1))
        hg.SetMaterialValue(m, "uOpenPBRSpecularColor", tints[1 + (i-1)//4])
    end)
    tinted:SetProbe(grey, grey, brdf)
    for _, path in ipairs({"forward", "aaa"}) do
        local pic = capture(tinted, path == "aaa")
        save(pic, "tint-" .. path)
        for row = 0, 2 do
            for col = 1, 4 do
                local x, y = center(4*row + col)
                local p = pic:GetPixelRGBA(x, y)
                local rgb = {2*p.r^2.2, 2*p.g^2.2, 2*p.b^2.2}
                -- Rotate RGB back to the same tint order for all three rows.
                local high, mid, low = rgb[row+1], rgb[(row+1)%3+1], rgb[(row+2)%3+1]
                local ok = math.abs(high - 1) <= .02
                if col == 1 then
                    ok = ok and math.abs(mid - 1) <= .02 and math.abs(low - 1) <= .02
                elseif col >= 3 then
                    ok = ok and high - mid > .02 and mid - low > .02 and low > 0
                end
                if col == 4 or not ok then
                    print(("tint %s, row %d column %d RGB %.6f %.6f %.6f"):format(path, row+1, col, table.unpack(rgb)))
                end
                passed = passed and ok
            end
        end
    end
    return passed
end

local function run(win)
    hg.RenderReset(width, height, 0)
    hg.Frame()
    assert(hg.AddAssetsFolder(assets))
    local baked = refs .. "/probes_compiled"
    assert(hg.AddAssetsFolder(baked), "Compile the probe-size variants first")
    if overlay then assert(hg.AddAssetsFolder(overlay)) end
    local res, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
    local sphere = res:AddModel("sphere", hg.LoadModelFromAssets("materials/sphere.geo"))
    local program = hg.LoadPipelineProgramRefFromAssets("core/shader/openpbr.hps", res, hg.GetForwardPipelineInfo())
    local fb = hg.CreateFrameBuffer(width, height, hg.TF_RGBA32F, hg.TF_D24, 0, "ibl")
    local target = res:AddTexture("ibl", hg.GetColorTexture(fb))
    local readback = hg.CreateTexture(width, height, "readback", hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA32F)
    local function capture(scene, advanced)
        local pic = hg.Picture(width, height, hg.PF_RGBA32F)
        local view, aaa, config
        if advanced then
            config = hg.ForwardPipelineAAAConfig()
            config.exposure, config.gamma, config.tone_mapping_operator = 1, 2.2, hg.FPAAATM_Linear
            config.bloom_intensity, config.motion_blur, config.sharpen = 0, 0, 0
            config.temporal_aa_weight, config.sample_count = .1, 2
            aaa = hg.CreateForwardPipelineAAAFromAssets("core", config, hg.BR_Half, hg.BR_Half)
            assert(hg.IsValid(aaa), "Incomplete AAA assets")
            for frame = 0, 63 do
                scene:Update(0)
                view = hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, res, aaa, config, frame, fb.handle)
                if frame < 63 then
                    hg.Frame()
                    hg.UpdateWindow(win)
                end
            end
        else
            scene:Update(0)
            view = hg.SubmitSceneToPipeline(0, scene, rect, true, pipeline, res, fb.handle)
        end
        local ready = hg.CaptureTexture(view, res, target, readback, pic)
        for _ = 1, 32 do
            local frame = hg.Frame()
            hg.UpdateWindow(win)
            if frame >= ready then
                if aaa then hg.DestroyForwardPipelineAAA(aaa) end
                return pic
            end
        end
        error("Probe readback timeout")
    end
    local function texture(name) return hg.LoadTextureFromAssets("core/pbr/" .. name, 0, res) end
    local brdf = texture("brdf.dds")
    local black
    local sets, order = {}, {}
    local anchor = {old = {}, gpu = {}}
    -- Establish the 256px reference first. Reserve the second HDR and 1024px
    -- bake for validation, along with the interleaved roughness values.
    for _, setup in ipairs({{"probe", 256}, {"probe64", 64}, {"probe128", 128},
                            {"probe512", 512}, {"probe1024", 1024}, {"blue_sky", 128}}) do
        local probe, side = table.unpack(setup)
        local sky = probe == "blue_sky"
        local root = (sky or probe == "probe") and assets or baked
        local irradiance, radiance = texture(probe .. ".hdr.irradiance"), texture(probe .. ".hdr.radiance")
        local mips = levels(res, root, probe, side)
        black = black or constant_cube(res, "black", 0)
        for _, suffix in ipairs((sky or side == 1024) and {"test"} or {"train", "test"}) do
            local name, roughness = probe .. "-" .. suffix, {}
            local source = (sky and "blue_sky" or "probe") .. "-" .. suffix
            for v in read(refs .. "/" .. source .. ".txt"):gmatch("%S+") do
                local r = assert(tonumber(v))
                assert(r >= 0 and r <= 1, "Invalid roughness in " .. name)
                roughness[#roughness + 1] = r
            end
            assert(#roughness == 12)
            local scene = scene_for(res, sphere, program, roughness)
            scene:SetProbe(irradiance, radiance, brdf)
            local actual = capture(scene)
            save(actual, name .. "-forward")
            -- A pure metal has no diffuse lobe. Black irradiance isolates the first
            -- bounce for the original mip fit without a second shader variant.
            scene:SetProbe(black, radiance, brdf)
            local single = capture(scene)
            save(single, name .. "-single")
            local pics = {}
            for level = 0, #mips do
                scene:SetProbe(black, mips[level], brdf)
                pics[level] = capture(scene)
            end
            local samples, ref = {}, reference(source)
            for i, r in ipairs(roughness) do
                samples[i] = measure(i, r, ref, single, actual, pics, side, source == "probe-test" and anchor)
            end
            sets[name], order[#order + 1] = samples, name
        end
    end
    local furnace_ok = furnace(res, sphere, program, brdf, capture)
    hg.DestroyFrameBuffer(fb)
    hg.DestroyTexture(readback)
    hg.DestroyForwardPipeline(pipeline)
    res:DestroyAll()

    local bias, slope = fit(sets["probe-train"])
    local small = fit_size({sets["probe64-train"], sets["probe128-train"]}, bias, slope)
    local large = fit_size({sets["probe512-train"]}, bias, slope)
    print(("fit size coefficients %.1f (small), %.1f (large)"):format(small, large))
    local mirror = sets["probe-train"][1]
    local gain = mirror.compensatedSum / mirror.sum
    local rough = sets["probe-train"][12]
    local roughGain = rough.compensatedSum / rough.sum
    print(("Mirror mean luminance relative to Cycles %.5f"):format(gain))
    print(("Rough metal mean luminance relative to Cycles %.5f -> %.5f"):format(rough.gpuSum/rough.sum, roughGain))
    -- A reversed roughness axis in core/pbr/brdf.dds gives about 0.35 here.
    local passed = furnace_ok and mirror.roughness == 0 and math.abs(1 - gain) < .1
        and rough.roughness == 1 and math.abs(1 - roughGain) < .2
    local csv <close> = assert(io.open(out .. "/openpbr-ibl.csv", "w"))
    local energy <close> = assert(io.open(out .. "/openpbr-energy.csv", "w"))
    energy:write("set,roughness,face_size,cycles_mean,single_mean,compensated_mean,single_linear_rmse,compensated_linear_rmse\n")
    csv:write("set,roughness,face_size,last_mip,old_lod_clamped,best_lod,fitted_lod,old_shape,fitted_shape,gpu_shape,",
              "old_linear_rmse,fitted_linear_rmse,gpu_linear_rmse,gpu_vs_fit_relative_rms,",
              "old_vs_256_rmse,gpu_vs_256_rmse\n")
    for _, name in ipairs(order) do
        passed = report(csv, name, sets[name], bias, slope, small, large) and passed
        passed = report_energy(energy, name, sets[name]) and passed
    end
    if check then assert(passed, "OpenPBR regression or stale shader, see furnace checks, openpbr-ibl.csv and openpbr-energy.csv") end
end

hg.WindowSystemInit()
local win = assert(hg.RenderInit("OpenPBR HDR calibration", width, height, 0))
local ok, err = xpcall(run, debug.traceback, win)
collectgarbage()
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
if not ok then error(err) end
