-- Actual AAA GPU path: HDR appearance, global sort, depth, jitter and view reservations.
local module, assets, fixtures, output = assert(arg[1]), assert(arg[2]), assert(arg[3]), assert(arg[4])
package.cpath = module .. '/?.so;' .. module .. '/?.dll;' .. package.cpath
local hg = require('harfang')
hg.WindowSystemInit()
local win = assert(hg.RenderInit('Gaussian AAA probe', 320, 240,
    arg[5] == 'dx11' and hg.RT_Direct3D11 or hg.RT_Metal))
local width, height = 128, 96
hg.RenderReset(width, height, 0)
hg.Frame()
hg.AddAssetsFolder(assets)
local resources, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
local context = hg.CreateSceneGaussianSplatRenderContextFromAssets('core/gaussian_splatting')
local config = hg.ForwardPipelineAAAConfig()
config.temporal_aa_weight = 1 -- isolate current-frame math from history
config.motion_blur = 0
config.bloom_intensity = 0
config.gamma = 1
local aaa = hg.CreateForwardPipelineAAAFromAssets('core', config, hg.BR_Half, hg.BR_Half)
assert(hg.IsValid(aaa), 'AAA resources missing; supply the complete compiled core package')
local scene = hg.Scene()
scene.canvas.color = hg.Color(0,0,0,0)
local function cloud(name)
    local node = scene:CreateNode(name)
    node:SetTransform(scene:CreateTransform())
    node:SetGaussianSplat(scene:CreateGaussianSplat(hg.LoadGaussianSplatAssetFromFile(fixtures .. '/' .. name .. '.hgs', resources)))
    return node
end
local red, green, gray = cloud('red'), cloud('green'), cloud('gray')
gray:Disable()
local light = hg.CreatePointLight(scene, hg.TranslationMat4(hg.Vec3(0,0,2)), 0, hg.Color(1,0,0), 1, hg.Color(0,0,0), 0, 10)
light:Disable()
local color = hg.CreateTexture(width,height,'aaa-color',hg.TF_RenderTarget,hg.TF_RGBA8)
local depth = hg.CreateTexture(width,height,'aaa-depth',hg.TF_RenderTarget,hg.TF_D24)
local fb = hg.CreateFrameBuffer(color,depth,'aaa-target')
local readback = hg.CreateTexture(width,height,'aaa-readback',hg.TF_ReadBack | hg.TF_BlitDestination,hg.TF_RGBA8)
local color_ref = resources:AddTexture('aaa-color',color)
local view = hg.ComputePerspectiveViewState(hg.Mat4.Identity,hg.Deg(60),.05,100,hg.Vec2(width/height,1))
local frame_index, checks = 0, 0
local function render(name, classic, valid)
    scene:Update(0)
    local next_view, passes
    if classic then
        next_view, passes = hg.SubmitSceneToPipeline(0,scene,hg.IntRect(0,0,width,height),view,pipeline,resources,context,fb.handle)
    else
        next_view, passes = hg.SubmitSceneToPipeline(0,scene,hg.IntRect(0,0,width,height),view,pipeline,resources,aaa,config,frame_index,context,fb.handle)
    end
    assert(context.result.ok == (valid ~= false), context.result.message)
    assert(not context.settings.environment.linear_output, 'AAA leaked its HDR setting into the caller context')
    if context.result.ok and context.result.count > 0 then
        assert(context.result.draw_view > hg.GetSceneForwardPipelinePassViewId(passes,hg.SFPP_Opaque))
        assert(context.result.draw_view < hg.GetSceneForwardPipelinePassViewId(passes,hg.SFPP_Transparent))
    end
    local p = hg.Picture(width,height,hg.PF_RGBA32)
    local ready = hg.CaptureTexture(next_view,resources,color_ref,readback,p)
    local frame = hg.Frame()
    for i=1,32 do if frame>=ready then break end; hg.UpdateWindow(win); frame=hg.Frame() end
    assert(frame>=ready)
    assert(hg.SavePNG(p,output .. '/aaa-' .. name .. '.png'))
    checks=checks+1
    return p:GetPixelRGBA(width//2,height//2), next_view
end
local function near(a,b,tolerance)
    assert(math.abs(a-b) < (tolerance or .012), string.format('%.6f != %.6f',a,b))
end
local function linear(v) return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4 end
local function mapped(v) return (v*config.exposure/(1+v/config.exposure))^(1/config.gamma) end
local function probe()
    local p = render('native-sort')
    assert(p.g>p.r and p.r>.08, 'AAA failed to blend globally sorted red and green splats')
    for i=0,7 do
        frame_index=i
        p=render('jitter-'..i)
        assert(p.g>p.r and p.r>.08, 'A TAA jitter frame lost the splats')
    end
    frame_index=0
    red:Disable();green:Disable()
    local empty, empty_views=render('empty')
    assert(empty.r+empty.g+empty.b<.01)
    gray:Enable();context.mode=hg.GSDM_Points;context.point_size=12
    p=render('hdr-gray')
    near(p.r,mapped(linear(.2)));near(p.g,mapped(linear(.3)));near(p.b,mapped(linear(.4)))
    light:Enable()
    p=render('hdr-light')
    near(p.r,mapped(2*linear(.2)));near(p.g,mapped(linear(.3)))
    light:GetLight():SetDiffuseIntensity(.5)
    p=render('hdr-light-intensity');near(p.r,mapped(1.5*linear(.2)))
    light:Disable()
    scene.environment.fog_near=1;scene.environment.fog_far=3;scene.environment.fog_color=hg.Color(.1,.2,.3)
    p=render('hdr-fog')
    near(p.r,mapped((linear(.2)+.1)/2));near(p.g,mapped((linear(.3)+.2)/2))
    scene.environment.fog_far=0;scene.environment.fog_near=0
    config.gamma=2.2;config.exposure=2
    p=render('exposure-gamma')
    near(p.r,mapped(linear(.2)));near(p.g,mapped(linear(.3)));near(p.b,mapped(linear(.4)))
    p=render('classic-after-aaa',true)
    near(p.r,.2);near(p.g,.3);near(p.b,.4)
    config.gamma=1;config.exposure=1
    context.mode=hg.GSDM_Native
    local settings=context.settings;settings.view_limit=empty_views+1;context.settings=settings
    local _,used=render('budget',false,false)
    assert(used==empty_views, 'Rejected Gaussian work consumed AAA post-processing views')
    assert(context.settings.view_limit==empty_views+1, 'AAA leaked its reserved view budget')
    settings.view_limit=256;context.settings=settings
    config.dof_focus_length=1;config.dof_focus_point=2
    render('dof-reservation')
    config.dof_focus_length=0
    gray:Disable();red:Enable();green:Enable()
    local program=hg.LoadPipelineProgramRefFromAssets('core/shader/default.hps',resources,hg.GetForwardPipelineInfo())
    local mat=hg.CreateMaterial(program,'uDiffuseColor',hg.Vec4(0,0,1,1))
    local model=resources:AddModel('cube',hg.CreateCubeModel(hg.VertexLayoutPosFloatNormUInt8(),1,1,1))
    local cube=hg.CreateObject(scene,hg.TranslationMat4(hg.Vec3(0,0,1)),model,{mat})
    scene.environment.ambient=hg.Color(1,1,1)
    red:Disable();green:Disable()
    local opaque=render('mesh-only')
    assert(opaque.b>.1)
    red:Enable();green:Enable()
    for _,mode in ipairs({hg.GSDM_Native,hg.GSDM_Points}) do
        context.mode=mode
        p=render('mesh-depth-'..mode)
        near(p.r,opaque.r);near(p.g,opaque.g);near(p.b,opaque.b)
    end
    context.mode=hg.GSDM_Native
    cube:GetTransform():SetPos(hg.Vec3(0,0,4))
    p=render('splats-in-front')
    assert(p.g>p.b and p.r>.05, 'Background mesh covered foreground Gaussians')
end
local ok,failure=xpcall(probe,debug.traceback)
hg.DestroySceneGaussianSplatRenderContext(context)
hg.DestroyForwardPipelineAAA(aaa)
hg.DestroyFrameBuffer(fb);resources:DestroyAll();hg.DestroyTexture(depth);hg.DestroyTexture(readback)
hg.DestroyForwardPipeline(pipeline);hg.RenderShutdown();hg.DestroyWindow(win);hg.WindowSystemShutdown()
assert(ok,failure)
print('PASS Gaussian AAA probe: '..checks..' captures, HDR, light/fog, depth, global sort, all jitter phases and view budgets')
