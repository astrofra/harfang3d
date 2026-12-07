-- GPU contract checks for scene fog and the highest-priority point light.
local module, assets, fixtures, output = assert(arg[1]), assert(arg[2]), assert(arg[3]), assert(arg[4])
local point_light_compiled = arg[6] ~= 'no-point-light'
package.cpath = module .. '/?.so;' .. module .. '/?.dll;' .. package.cpath
local hg = require('harfang')
hg.WindowSystemInit()
local win = assert(hg.RenderInit('Gaussian environment probe', 320, 240,
    arg[5] == 'dx11' and hg.RT_Direct3D11 or hg.RT_Metal))
hg.AddAssetsFolder(assets)
local resources, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
local context = hg.CreateSceneGaussianSplatRenderContextFromAssets('core/gaussian_splatting')
local scene = hg.Scene()
scene.canvas.color = hg.Color(0,0,0,0)
local cloud = scene:CreateNode('gray cloud')
cloud:SetTransform(scene:CreateTransform())
cloud:SetGaussianSplat(scene:CreateGaussianSplat(hg.LoadGaussianSplatAssetFromFile(fixtures .. '/gray.hgs', resources)))
local function light(name, color, priority)
    local n = hg.CreatePointLight(scene, hg.TranslationMat4(hg.Vec3(0,0,2)), 2, color, 1, hg.Color(0,0,0), 0, priority)
    n:SetName(name)
    return n
end
local low = light('low green', hg.Color(0,1,0), 1)
local high = light('high red', hg.Color(1,0,0), 10)
-- Fill all regular forward slots with higher-priority spots. The requested
-- main point light must still come from the complete scene light set.
for i=1,8 do
    hg.CreateSpotLight(scene, hg.TranslationMat4(hg.Vec3(0,0,1)), 10, hg.Deg(20), hg.Deg(30),
        hg.Color(0,0,1), hg.Color(0,0,0), 100+i)
end
hg.CreateLinearLight(scene, hg.Mat4.Identity, hg.Color(0,0,1), hg.Color(0,0,0), 1000)
local color = hg.CreateTexture(64,64,'environment-color',hg.TF_RenderTarget,hg.TF_RGBA8)
local depth = hg.CreateTexture(64,64,'environment-depth',hg.TF_RenderTarget,hg.TF_D24)
local fb = hg.CreateFrameBuffer(color,depth,'environment-target')
local readback = hg.CreateTexture(64,64,'environment-readback',hg.TF_ReadBack | hg.TF_BlitDestination,hg.TF_RGBA8)
local color_ref = resources:AddTexture('environment-color',color)
local default_view = hg.ComputePerspectiveViewState(hg.Mat4.Identity,hg.Deg(60),.05,100,hg.Vec2(1,1))
local function render(name, view, valid)
    scene:Update(0)
    local next_view = hg.SubmitSceneToPipeline(0,scene,hg.IntRect(0,0,64,64),view or default_view,pipeline,resources,context,fb.handle)
    if valid == false then assert(not context.result.ok) else assert(context.result.ok,context.result.message) end
    local p = hg.Picture(64,64,hg.PF_RGBA32)
    local ready = hg.CaptureTexture(next_view,resources,color_ref,readback,p)
    local frame = hg.Frame()
    for i=1,32 do if frame>=ready then break end; hg.UpdateWindow(win); frame=hg.Frame() end
    assert(frame>=ready)
    assert(hg.SavePNG(p,output .. '/environment-' .. name .. '.png'))
    return p
end
local checks = 0
local function compare(reference, actual, gain, fog, fogcolor)
    gain, fog, fogcolor = gain or {1,1,1}, fog or 0, fogcolor or {0,0,0}
    if not point_light_compiled then gain = {1,1,1} end
    local energy = 0
    for y=0,63 do for x=0,63 do
        local p,q = reference:GetPixelRGBA(x,y),actual:GetPixelRGBA(x,y)
        energy=energy+p.r+p.g+p.b
        for i,k in ipairs({'r','g','b'}) do
            local expected=p[k]*gain[i]*(1-fog)+fogcolor[i]*fog*p.a
            assert(math.abs(q[k]-expected)<2.1/255,string.format('RGB mismatch %d,%d %s: %.6f != %.6f',x,y,k,q[k],expected))
        end
        assert(math.abs(p.a-q.a)<.1/255,'Fog/light changed Gaussian opacity')
    end end
    assert(energy>1,'Empty reference')
    checks=checks+1
end
local function cached()
    if context.mode == hg.GSDM_Native then assert(context.result.dispatches==0,'Environment invalidated projection/sort cache') end
end
local function probe()
    for _,mode in ipairs({hg.GSDM_Native,hg.GSDM_Points}) do
        context.mode=mode; context.point_size=12
        context.scene_fog=true; context.scene_point_light=false; context.point_light_strength=1
        scene.environment.fog_near=0;scene.environment.fog_far=0
        high:Enable();low:Enable();high:GetLight():SetPriority(10);low:GetLight():SetPriority(1)
        high:GetLight():SetRadius(2);high:GetLight():SetDiffuseIntensity(1)
        high:GetTransform():SetPos(hg.Vec3(0,0,2))
        local prefix=tostring(mode)..'-'
        local base=render(prefix..'baseline')
        context.scene_point_light=true
        compare(base,render(prefix..'highest'),{2,1,1});cached()
        assert(context.main_point_light_name=='high red')
        low:GetLight():SetPriority(20)
        compare(base,render(prefix..'priority'),{1,2,1});cached()
        assert(context.main_point_light_name=='low green')
        high:GetLight():SetPriority(20)
        compare(base,render(prefix..'tie'),{1,2,1});cached()
        assert(context.main_point_light_name=='low green','Equal priority must use lowest node index')
        low:Disable()
        compare(base,render(prefix..'disabled'),{2,1,1});cached()
        high:Disable()
        compare(base,render(prefix..'no-point'));cached()
        assert(context.main_point_light_name=='')
        high:Enable();high:GetTransform():SetPos(hg.Vec3(0,0,3))
        compare(base,render(prefix..'radius'),{1.5,1,1});cached()
        high:GetLight():SetDiffuseIntensity(.5)
        compare(base,render(prefix..'intensity'),{1.25,1,1});cached()
        context.point_light_strength=2
        compare(base,render(prefix..'strength'),{1.5,1,1});cached()
        context.point_light_strength=0
        compare(base,render(prefix..'zero-strength'));cached()
        context.point_light_strength=1;high:GetLight():SetDiffuseIntensity(1)
        high:GetLight():SetRadius(.5)
        compare(base,render(prefix..'outside-radius'));cached()
        high:GetLight():SetRadius(0)
        compare(base,render(prefix..'unbounded'),{2,1,1});cached()
        context.scene_point_light=false
        scene.environment.fog_color=hg.Color(.1,.2,.3)
        scene.environment.fog_near=1;scene.environment.fog_far=3
        compare(base,render(prefix..'half-fog'),nil,.5,{.1,.2,.3});cached()
        scene.environment.fog_far=2
        compare(base,render(prefix..'full-fog'),nil,1,{.1,.2,.3});cached()
        scene.environment.fog_near=2;scene.environment.fog_far=4
        compare(base,render(prefix..'before-fog'));cached()
        scene.environment.fog_far=2
        compare(base,render(prefix..'zero-fog-range'));cached()
        scene.environment.fog_near=3;scene.environment.fog_far=1
        compare(base,render(prefix..'reverse-fog-range'),nil,.5,{.1,.2,.3});cached()
        scene.environment.fog_near=1;scene.environment.fog_far=3
        context.scene_point_light=true
        compare(base,render(prefix..'light-then-fog'),{2,1,1},.5,{.1,.2,.3});cached()
        context.scene_point_light=false;context.scene_fog=false
        compare(base,render(prefix..'fog-toggle'));cached()

        -- Nontrivial camera and off-axis projection exercise reconstruction of
        -- the centre from the atlas, and view-space/world-space light agreement.
        local camera=hg.TransformationMat4(hg.Vec3(.1,-.05,-.4),hg.Vec3(.03,.07,0))
        local view=hg.ComputePerspectiveViewState(camera,hg.Deg(60),.05,100,hg.Vec2(1,1))
        view.proj=hg.ComputePerspectiveProjectionMatrix(.05,100,1/math.tan(hg.Deg(30)),hg.Vec2(1,1),hg.Vec2(.07,-.04))
        local shifted=render(prefix..'shifted-baseline',view)
        context.scene_point_light=true;high:GetLight():SetRadius(2)
        compare(shifted,render(prefix..'shifted-light',view),{1.5,1,1});cached()
        context.scene_point_light=false;context.scene_fog=true
        local view_center=hg.InverseFast(camera)*hg.Vec3(0,0,2)
        compare(shifted,render(prefix..'shifted-fog',view),nil,(view_center.z-1)/2,{.1,.2,.3});cached()
        if mode==hg.GSDM_Points then
            context.scene_fog=false
            local ortho=hg.ComputeOrthographicViewState(camera,4,.05,100,hg.Vec2(1,1))
            local p=render(prefix..'ortho-baseline',ortho)
            context.scene_fog=true;context.scene_point_light=true
            compare(p,render(prefix..'ortho-effects',ortho),{1.5,1,1},(view_center.z-1)/2,{.1,.2,.3})
        end
        scene.environment.fog_far=math.huge
        render(prefix..'invalid-fog',nil,false)
        scene.environment.fog_far=0;scene.environment.fog_near=0
        context.scene_point_light=true;context.point_light_strength=-1
        render(prefix..'invalid-strength',nil,false)
        context.point_light_strength=1
    end
    -- Keep mesh depth intact even when the splat behind it is fully fogged/lit.
    context.scene_fog=true;context.scene_point_light=true
    scene.environment.fog_near=0;scene.environment.fog_far=1
    local program=hg.LoadPipelineProgramRefFromAssets('core/shader/default.hps',resources,hg.GetForwardPipelineInfo())
    local mat=hg.CreateMaterial(program,'uDiffuseColor',hg.Vec4(0,0,1,1))
    local model=resources:AddModel('cube',hg.CreateCubeModel(hg.VertexLayoutPosFloatNormUInt8(),1,1,1))
    hg.CreateObject(scene,hg.TranslationMat4(hg.Vec3(0,0,1)),model,{mat})
    scene.environment.ambient=hg.Color(1,1,1)
    cloud:GetGaussianSplat():SetEnabled(false)
    local opaque=render('mesh-only'):GetPixelRGBA(32,32)
    assert(opaque.b>.1)
    cloud:GetGaussianSplat():SetEnabled(true)
    for _,mode in ipairs({hg.GSDM_Native,hg.GSDM_Points}) do
        context.mode=mode
        local p=render('mesh-depth-'..mode):GetPixelRGBA(32,32)
        assert(math.abs(p.r-opaque.r)<.005 and math.abs(p.g-opaque.g)<.005 and math.abs(p.b-opaque.b)<.005)
    end
end
local ok,failure=xpcall(probe,debug.traceback)
hg.DestroySceneGaussianSplatRenderContext(context)
hg.DestroyFrameBuffer(fb);resources:DestroyAll();hg.DestroyTexture(depth);hg.DestroyTexture(readback)
hg.DestroyForwardPipeline(pipeline);hg.RenderShutdown();hg.DestroyWindow(win);hg.WindowSystemShutdown()
assert(ok,failure)
print('PASS Gaussian environment probe: '..checks..' image comparisons, fog/alpha, point priority, attenuation, cache, camera, preview, depth')
