-- lua harfang/tests/openpbr_probe.lua ASSETS OUTPUT
-- Requires compiled core/ assets, a graphics device and the matching Lua module.
local hg = require("harfang")
local assets, output = assert(arg[1], "Missing asset root"), assert(arg[2], "Missing output directory")
assert(hg.IsDir(output) or hg.MkDir(output), "Cannot create output directory")
local width, height, last_frame = 1024, 512, 63

local function create_scene(res)
    local scene = hg.Scene()
    local function texture(name) return hg.LoadTextureFromAssets("core/pbr/" .. name, 0, res) end
    scene:SetProbe(texture("probe.hdr.irradiance"), texture("probe.hdr.radiance"), texture("brdf.dds"))
    scene.environment.ambient = hg.Color.Black
    local camera = hg.TranslationMat4(hg.Vec3(0, 0, -13))
    scene:SetCurrentCamera(hg.CreateCamera(scene, camera, 0.1, 50, 2 * math.atan(2 / 13)))
    local key = hg.CreateLinearLight(scene, hg.RotationMat4(hg.Deg3(32, 31, 0)),
        hg.Color(1.25, 1.18, 1.1), hg.Color(0.55, 0.52, 0.48), 1, hg.LST_Map, 0.0005, hg.Vec4(8, 16, 24, 40))
    local fill = hg.CreateSpotLight(scene, hg.Mat4LookAt(hg.Vec3(4, 3, -5), hg.Vec3.Zero), 0,
        hg.Deg(24), hg.Deg(47), hg.Color(0.35, 0.42, 0.53), hg.Color(0.22, 0.27, 0.32), 1, hg.LST_Map, 0.0001, 0.1, 20)

    local function shader(name)
        return hg.LoadPipelineProgramRefFromAssets("core/shader/" .. name .. ".hps", res, hg.GetForwardPipelineInfo())
    end
    local openpbr, pbr = shader("openpbr"), shader("pbr")
    local function material(program, uniforms)
        local m = hg.CreateMaterial(program)
        for name, value in pairs(uniforms) do hg.SetMaterialValue(m, name, value) end
        hg.UpdateMaterialPipelineProgramVariant(m, res)
        return m
    end
    local layout = hg.VertexLayoutPosFloatNormUInt8()
    local sphere = res:AddModel("sphere", hg.CreateSphereModel(layout, 0.81, 64, 128))
    local card = res:AddModel("card", hg.CreateCubeModel(layout, 1.45, 1.45, 0.04))
    local wall = res:AddModel("wall", hg.CreateCubeModel(layout, 12, 6, 0.08))
    local function place(x, y, z, model, m)
        return hg.CreateObject(scene, hg.TranslationMat4(hg.Vec3(x, y, z)), model, {m})
    end
    local vec = hg.Vec4
    local function opaque(r, g, b, roughness, metalness, diffuse_roughness)
        return material(openpbr, {
            uOpenPBRBaseColor = vec(r, g, b, 1),
            uOpenPBRBase = vec(1, diffuse_roughness or 0, metalness, 1),
            uOpenPBRSpecular = vec(1, roughness, 1.5, 0)
        })
    end

    place(0, 0, 1.1, wall, opaque(0.17, 0.19, 0.22, 0.9, 0))
    local first = place(-3, 1, 0, sphere, material(openpbr, {}))
    place(-1, 1, 0, card, material(openpbr, {
        uOpenPBRBaseColor = vec(0.18, 0.18, 0.18, 1), uOpenPBRSpecular = vec(0, 0.3, 1.5, 0)
    }))
    place(1, 1, 0, sphere, opaque(0.95, 0.55, 0.35, 0.22, 1))
    place(3, 1, 0, card, material(openpbr, {
        uOpenPBRBase = vec(0, 0, 0, 1), uOpenPBRSpecular = vec(0, 0.3, 1.5, 0),
        uOpenPBREmission = vec(1, 1, 1, 25)
    }))
    local blue = vec(0.045, 0.19, 0.56, 1)
    place(-3, -1, 0, sphere, material(pbr, {
        uBaseOpacityColor = blue, uOcclusionRoughnessMetalnessColor = vec(1, 0.36, 0, 1), uSelfColor = vec(0, 0, 0, 1)
    }))
    place(-1, -1, 0, sphere, opaque(blue.x, blue.y, blue.z, 0.36, 0))
    place(1, -1, 0, sphere, opaque(0.63, 0.14, 0.04, 0.74, 0, 1))
    place(3, -1, 0, sphere, opaque(0.95, 0.55, 0.35, 0.6, 1))
    local explicit = material(openpbr, {
        uOpenPBRBaseColor = vec(0.8, 0.8, 0.8, 1), uOpenPBRBase = vec(1, 0, 0, 1),
        uOpenPBRSpecularColor = vec(1, 1, 1, 1), uOpenPBRSpecular = vec(1, 0.3, 1.5, 0),
        uOpenPBREmission = vec(1, 1, 1, 0)
    })
    -- At normal incidence with GGX roughness 1, D = 1/pi and G = 1.
    -- A light with diffuse pi and specular 4*pi cancels both BRDF denominators.
    local function direct_control()
        key:GetTransform():SetRot(hg.Vec3.Zero)
        key:GetLight():SetDiffuseColor(hg.Color.White)
        key:GetLight():SetDiffuseIntensity(math.pi)
        key:GetLight():SetSpecularColor(hg.Color.White)
        key:GetLight():SetSpecularIntensity(4 * math.pi)
        fill:GetLight():SetDiffuseIntensity(0)
        fill:GetLight():SetSpecularIntensity(0)
        -- Disable indirect lighting. The tint affects reflection only.
        place(0, 0, -2, card, material(openpbr, {
            uOpenPBRBaseColor = vec(0.18, 0.18, 0.18, 1), uOpenPBRBase = vec(1, 0, 0, 0),
            uOpenPBRSpecular = vec(1, 1, 1.5, 0), uOpenPBRSpecularColor = vec(1, 0.5, 0, 1)
        }))
    end
    local function mapped_control()
        local m = material(openpbr, {
            uOpenPBRBase = vec(1, 0, 1, 1), uOpenPBRSpecular = vec(0.25, 0.3, 1.5, 0),
            uOpenPBREmission = vec(1, 0.5, 0.25, 25)
        })
        local pictures = {} -- The texture upload borrows these pixels until the next render frames.
        local function bind(name, stage, r, g, b)
            local pixel = hg.Picture(1, 1, hg.PF_RGBA32)
            pixel:SetPixelRGBA(0, 0, hg.ColorI(r, g, b))
            pictures[#pictures + 1] = pixel
            local t = res:AddTexture(name, hg.CreateTextureFromPicture(pixel, name, 0, hg.TF_RGBA8))
            hg.SetMaterialTexture(m, name, t, stage)
        end
        bind("uBaseOpacityMap", 0, 128, 64, 192)
        bind("uOcclusionRoughnessMetalnessMap", 1, 0, 255, 0)
        bind("uSelfMap", 4, 64, 128, 255)
        hg.UpdateMaterialPipelineProgramVariant(m, res)
        local uv = hg.VertexLayoutPosFloatNormUInt8TexCoord0UInt8()
        place(0, 0, -3, res:AddModel("uv-card", hg.CreateCubeModel(uv, 1, 1, 0.04)), m)
        return pictures
    end
    return {
        scene = scene, first = first:GetObject(), explicit = explicit,
        key = key:GetLight(), fill = fill:GetLight(), direct = direct_control, mapped = mapped_control
    }
end

local function rgb(image, x, y)
    local p = image:GetPixelRGBA(x, y)
    return math.floor(255 * p.r + 0.5), math.floor(255 * p.g + 0.5), math.floor(255 * p.b + 0.5)
end

local function check_shadows(name, shadowed, unshadowed)
    local count = 0
    for y = 0, height - 1, 4 do
        for x = 0, width - 1, 4 do
            local a, b = shadowed:GetPixelRGBA(x, y), unshadowed:GetPixelRGBA(x, y)
            if (b.g - a.g) * 255 > 3.5 then count = count + 1 end
        end
    end
    print("probe: " .. name .. " shadow samples " .. count)
    assert(count > 100, "Missing shadows in " .. name)
end

local function check(name, reference, explicit)
    local max_default = 0
    for y = 40, 216, 4 do
        for x = 40, 216, 4 do
            local a, b = reference:GetPixelRGBA(x, y), explicit:GetPixelRGBA(x, y)
            max_default = math.max(max_default, math.abs(a.r - b.r), math.abs(a.g - b.g), math.abs(a.b - b.b))
        end
    end
    local r, g, b = rgb(reference, 896, 128)
    local cr, cg, cb = rgb(reference, 640, 128)
    local lr, lg, lb = rgb(reference, 128, 384)
    local br, bg, bb = rgb(reference, 384, 384)
    print(string.format("probe: %s max default delta %.1f, emission %d/%d/%d, copper %d/%d/%d, legacy %d/%d/%d, blue %d/%d/%d",
        name, 255 * max_default, r, g, b, cr, cg, cb, lr, lg, lb, br, bg, bb))
    assert(max_default * 255 <= 1.01, "Omitted and explicit defaults differ")
    assert(math.max(math.abs(r - 136), math.abs(g - 136), math.abs(b - 136)) <= 1, "Emission or output encoding changed")
    assert(cr > cg and cg > cb, "Copper missing or neutral")
    assert(lb > lg and lg > lr and bb > bg and bg > br, "Blue PBR or OpenPBR sphere missing")
    -- At NoV = 1 a wrapping BRDF sampler used to add a bright dot to the rough orange sphere.
    local function blue(x) return reference:GetPixelRGBA(x, 384).b end
    assert(255 * math.abs(blue(640) - (blue(628) + blue(652)) / 2) <= 5, "BRDF lookup discontinuity")
end

local function check_direct(name, image, mapped)
    local codes = {rgb(image, width // 2, height // 2)}
    print("probe: " .. name .. (mapped and " textured " or " normal incidence ") .. table.concat(codes, "/"))
    local f0 = ((1.5 - 1) / (1.5 + 1)) ^ 2 * (mapped and 0.25 or 1)
    for i, tint in ipairs({1, 0.5, 0}) do
        local linear = (1 - f0) * 0.18 + tint * f0
        if mapped then
            local srgb = ({128, 64, 192})[i] / 255
            local emission = 0.25 * ({1, 0.5, 0.25})[i] * ({64, 128, 255})[i] / 255
            linear = (1 - f0) * ((srgb + 0.055) / 1.055) ^ 2.4 + f0 + emission
        end
        local expected = math.floor(255 * linear ^ (1 / 2.2) + 0.5)
        assert(math.abs(codes[i] - expected) <= 1, "Normal-incidence reflection outside one RGB code in " .. name)
    end
end

local function run(window)
    hg.RenderReset(width, height, 0)
    hg.Frame()
    assert(hg.AddAssetsFolder(assets))
    print("probe: " .. hg.GetBuildSHA() .. " " .. hg.GetRendererName(hg.GetRendererType()))
    local res, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
    local fixture = create_scene(res)
    local scene = fixture.scene
    local rect = hg.IntRect(0, 0, width, height)
    local fb = hg.CreateFrameBuffer(width, height, hg.TF_RGBA8, hg.TF_D24, 0, "openpbr")
    local target = res:AddTexture("openpbr", hg.GetColorTexture(fb))
    local readback = hg.CreateTexture(width, height, "readback", hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA8)
    local config = hg.ForwardPipelineAAAConfig()
    config.exposure, config.gamma, config.tone_mapping_operator = 1, 2.2, hg.FPAAATM_Linear
    config.bloom_intensity, config.motion_blur, config.sharpen = 0, 0, 0
    config.temporal_aa_weight, config.sample_count = 0.1, 2
    local function capture(name)
        local image = hg.Picture(width, height, hg.PF_RGBA32)
        local aaa
        if name == "aaa" then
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
        return image
    end
    local reference, paths = {}, {"forward", "aaa"}
    for _, name in ipairs(paths) do
        reference[name] = capture(name)
        assert(hg.SavePNG(reference[name], output .. "/openpbr-mixed-" .. name .. ".png"))
    end
    fixture.first:SetMaterial(0, fixture.explicit)
    for _, name in ipairs(paths) do check(name, reference[name], capture(name)) end
    for _, name in ipairs(paths) do
        fixture.key:SetShadowType(hg.LST_None)
        fixture.fill:SetShadowType(hg.LST_None)
        local unshadowed = capture(name)
        check_shadows(name .. " both", reference[name], unshadowed)
        local function check_light(light_name, light)
            light:SetShadowType(hg.LST_Map)
            check_shadows(name .. " " .. light_name, capture(name), unshadowed)
            light:SetShadowType(hg.LST_None)
        end
        check_light("directional", fixture.key)
        check_light("spot", fixture.fill)
    end
    fixture.direct()
    for _, name in ipairs(paths) do check_direct(name, capture(name)) end
    local pictures = fixture.mapped()
    for _, name in ipairs(paths) do check_direct(name, capture(name), true) end
    pictures = nil
    hg.DestroyTexture(readback)
    hg.DestroyFrameBuffer(fb)
    hg.DestroyForwardPipeline(pipeline)
end

hg.WindowSystemInit()
local win = assert(hg.RenderInit("OpenPBR mixed-scene test", width, height, 0))
local ok, err = xpcall(run, debug.traceback, win)
collectgarbage()
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
if not ok then error(err) end
