-- Compare baked geometry/SH with the same similarity transform on a scene node.
local module, assets, root = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.cpath = module .. '/?.so;' .. module .. '/?.dll;' .. package.cpath
local hg = require('harfang')
hg.WindowSystemInit()
local win = assert(hg.RenderInit('Gaussian cooking equivalence', 320, 240,
    arg[4] == 'dx11' and hg.RT_Direct3D11 or hg.RT_Metal))
hg.AddAssetsFolder(assets)
local resources, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
local context = hg.CreateSceneGaussianSplatRenderContextFromAssets('core/gaussian_splatting')
local scene = hg.Scene()
scene.canvas.color = hg.Color(0,0,0,0)
local function node(name, file)
    local n = scene:CreateNode(name)
    n:SetTransform(scene:CreateTransform())
    n:SetGaussianSplat(scene:CreateGaussianSplat(hg.LoadGaussianSplatAssetFromFile(root .. '/' .. file, resources)))
    return n
end
local original, baked = node('original', 'output-1.hgs'), node('baked', 'output-2.hgs')
original:GetTransform():SetPos(hg.Vec3(.1,-.2,3))
original:GetTransform():SetRot(hg.Vec3(hg.Deg(23),hg.Deg(-37),hg.Deg(71)))
original:GetTransform():SetScale(hg.Vec3(1.7,1.7,1.7))
local color = hg.CreateTexture(96,96,'cooking-color',hg.TF_RenderTarget,hg.TF_RGBA8)
local depth = hg.CreateTexture(96,96,'cooking-depth',hg.TF_RenderTarget,hg.TF_D24)
local framebuffer = hg.CreateFrameBuffer(color,depth,'cooking-target')
local readback = hg.CreateTexture(96,96,'cooking-readback',hg.TF_ReadBack | hg.TF_BlitDestination,hg.TF_RGBA8)
local color_ref = resources:AddTexture('cooking-color',color)
local function render(use_baked, pose)
    original:GetGaussianSplat():SetEnabled(not use_baked)
    baked:GetGaussianSplat():SetEnabled(use_baked)
    scene:Update(0)
    local view = hg.ComputePerspectiveViewState(hg.TranslationMat4(hg.Vec3(pose*.4,pose*.2,0)),hg.Deg(60),.05,100,hg.Vec2(1,1))
    local next_view = hg.SubmitSceneToPipeline(0,scene,hg.IntRect(0,0,96,96),view,pipeline,resources,context,framebuffer.handle)
    assert(context.result.ok,context.result.message)
    local picture = hg.Picture(96,96,hg.PF_RGBA32)
    local ready = hg.CaptureTexture(next_view,resources,color_ref,readback,picture)
    local frame = hg.Frame()
    for i=1,32 do if frame>=ready then break end; hg.UpdateWindow(win); frame=hg.Frame() end
    assert(frame>=ready)
    assert(hg.SavePNG(picture,root..'/'..(use_baked and 'baked-' or 'node-')..pose..'.png'))
    return picture
end
local function probe()
    local worst = 0
    for pose=-1,1 do
        local a,b = render(false,pose),render(true,pose)
        local energy = 0
        for y=0,95 do for x=0,95 do
            local p,q=a:GetPixelRGBA(x,y),b:GetPixelRGBA(x,y)
            worst=math.max(worst,math.abs(p.r-q.r),math.abs(p.g-q.g),math.abs(p.b-q.b))
            energy=energy+p.r+p.g+p.b
        end end
        assert(energy>10,'Both images are empty')
    end
    assert(worst<=2.01/255,'Baked/node rendering mismatch: '..worst)
    print('PASS baked/node covariance and SH3: maximum RGB error '..worst)
end
local ok, failure = xpcall(probe,debug.traceback)
hg.DestroySceneGaussianSplatRenderContext(context)
hg.DestroyFrameBuffer(framebuffer)
resources:DestroyAll()
hg.DestroyTexture(depth); hg.DestroyTexture(readback)
hg.DestroyForwardPipeline(pipeline)
hg.RenderShutdown(); hg.DestroyWindow(win); hg.WindowSystemShutdown()
assert(ok,failure)
