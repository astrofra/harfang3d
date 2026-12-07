-- Saari quality fixture: fixed source normalization and identical render settings.
-- Arguments: module directory, compiled core assets, output directory, model names.
package.cpath = arg[1] .. '/?.so;' .. package.cpath
local hg = require('harfang')
local work = arg[3] .. '/'
local names = arg[4] or 'reference,roundtrip'
local assets = arg[2] .. '/'
hg.WindowSystemInit()
local win = hg.RenderInit('Saari optimization comparison', 320, 180, hg.RT_Metal)
assert(win)
local resources = hg.PipelineResources()
local renderer = hg.CreateGaussianSplatRendererFromFile(assets .. 'core/gaussian_splatting')
local color = hg.CreateTexture(1280,720,'compare-color',hg.TF_RenderTarget,hg.TF_RGBA8)
local depth = hg.CreateTexture(1280,720,'compare-depth',hg.TF_RenderTarget,hg.TF_D24)
local fb = hg.CreateFrameBuffer(color,depth,'compare-target')
local readback = hg.CreateTexture(1280,720,'compare-readback',hg.TF_ReadBack | hg.TF_BlitDestination,hg.TF_RGBA8)
local color_ref = resources:AddTexture('compare-color',color)
local rect = hg.IntRect(0,0,1280,720)
local settings = hg.GaussianSplatRenderSettings()
local center = hg.Vec3(-2.289794921875,-4.0872802734375,65.5755615234375)
local scale = 0.0061123380887005314
local world = hg.TransformationMat4(hg.Vec3.Zero,hg.Vec3(-math.pi/2,0,0),hg.Vec3(scale,scale,scale)) * hg.TranslationMat4(center * -1)
local cameras = {}
for i=0,3 do
    local phase = ({0,0.9,2.1,4.4})[i+1]
    cameras[#cameras+1] = {0.5+0.15*math.sin(phase*2),0.4+0.4*math.sin(phase),0.85*(1+0.1*math.sin(phase))}
end
cameras[#cameras+1] = {0.5,0.4,1.3}
cameras[#cameras+1] = {0.35,0.8,0.65}
-- Additional poses fixed before the first metric experiment; all 12 are development/validation views.
for _, pose in ipairs({{0.42,0.12,0.76},{0.62,0.65,0.94},{0.45,-0.05,0.9},
                       {0.72,0.9,0.8},{0.3,1.3,0.7},{0.55,-0.8,1.05}}) do
    cameras[#cameras+1] = pose
end
for name in string.gmatch(names, '[^,]+') do
    local loaded = hg.LoadGaussianSplatModelFromFile(work .. name .. '.hgs')
    assert(loaded.ok,loaded.message)
    local data = hg.CreateGaussianSplatRenderData()
    local instance = hg.GaussianSplatInstance(loaded.model)
    instance.world = world
    for i, pose in ipairs(cameras) do
        local camera = hg.TrackballController(hg.Vec3(0,-0.35,0),pose[3],hg.QuaternionFromEuler(pose[1],pose[2],0,hg.RO_YXZ))
        local view = hg.ComputePerspectiveViewState(camera:ComputeWorld(),math.pi/3,0.01,100,hg.ComputeAspectRatioX(1280,720))
        hg.SetViewFrameBuffer(0,fb.handle)
        hg.SetViewRect(0,0,0,1280,720)
        hg.SetViewClear(0,hg.CF_Color | hg.CF_Depth,hg.Color(0.025,0.03,0.04,1),1)
        hg.Touch(0)
        local result,next_view = hg.SubmitGaussianSplats(1,rect,view,{instance},renderer,data,settings,fb.handle)
        assert(result.ok,result.message)
        local picture = hg.Picture(1280,720,hg.PF_RGBA32)
        local ready = hg.CaptureTexture(next_view,resources,color_ref,readback,picture)
        local frame = hg.Frame()
        for j=1,32 do
            if frame>=ready then break end
            hg.UpdateWindow(win); frame=hg.Frame()
        end
        assert(frame>=ready)
        assert(hg.SavePNG(picture,work .. name .. '-' .. i .. '.png'))
        print(string.format('CAPTURE %s %d count=%d gpu_bytes=%d',name,i,result.count,result.gpu_bytes))
    end
    hg.DestroyGaussianSplatRenderData(data)
    hg.DestroyGaussianSplatModel(loaded.model)
    for i=1,3 do hg.Frame() end
end
hg.DestroyGaussianSplatRenderer(renderer)
hg.DestroyFrameBuffer(fb)
resources:DestroyAll()
hg.DestroyTexture(depth); hg.DestroyTexture(readback)
hg.RenderShutdown(); hg.DestroyWindow(win); hg.WindowSystemShutdown()
