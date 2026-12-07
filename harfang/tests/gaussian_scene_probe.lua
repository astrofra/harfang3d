-- Arguments: module directory, compiled core assets, HGS fixtures, capture directory.
local module, assets, fixtures, output = assert(arg[1]), assert(arg[2]), assert(arg[3]), assert(arg[4])
package.cpath = module .. '/?.so;' .. module .. '/?.dll;' .. package.cpath
local hg = require('harfang')
hg.WindowSystemInit()
local win = hg.RenderInit('Gaussian scene integration probe', 320, 240,
    arg[5] == 'dx11' and hg.RT_Direct3D11 or hg.RT_Metal)
assert(win)
hg.AddAssetsFolder(assets)
local resources, pipeline = hg.PipelineResources(), hg.CreateForwardPipeline()
local context = hg.CreateSceneGaussianSplatRenderContextFromAssets('core/gaussian_splatting')
local scene = hg.Scene()
scene.canvas.color = hg.Color(0, 0, 0, 0)
local parent = scene:CreateNode('parent')
parent:SetTransform(scene:CreateTransform())
local function add(name, file, position)
    local node = scene:CreateNode(name)
    node:SetTransform(scene:CreateTransform(position or hg.Vec3(0, 0, 0)))
    node:GetTransform():SetParent(parent)
    node:SetGaussianSplat(scene:CreateGaussianSplat(hg.LoadGaussianSplatAssetFromFile(fixtures .. '/' .. file .. '.hgs', resources)))
    return node
end
local red, green = add('red', 'red'), add('green', 'green')
local outside = add('outside', 'red', hg.Vec3(10000, 0, 0))
assert(red:GetGaussianSplat():GetModelRef() == outside:GetGaussianSplat():GetModelRef())
local color = hg.CreateTexture(64, 64, 'scene-color', hg.TF_RenderTarget, hg.TF_RGBA8)
local depth = hg.CreateTexture(64, 64, 'scene-depth', hg.TF_RenderTarget, hg.TF_D24)
local fb = hg.CreateFrameBuffer(color, depth, 'scene-target')
local readback = hg.CreateTexture(64, 64, 'scene-readback', hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA8)
local color_ref = resources:AddTexture('scene-color', color)
local view = hg.ComputePerspectiveViewState(hg.Mat4.Identity, hg.Deg(60), .05, 100, hg.Vec2(1, 1))
local function render(name, camera)
    scene:Update(0)
    local next_view = hg.SubmitSceneToPipeline(0, scene, hg.IntRect(0, 0, 64, 64), camera or view, pipeline, resources, context, fb.handle)
    local picture = hg.Picture(64, 64, hg.PF_RGBA32)
    local ready = hg.CaptureTexture(next_view, resources, color_ref, readback, picture)
    local frame = hg.Frame()
    for i = 1, 32 do
        if frame >= ready then break end
        hg.UpdateWindow(win); frame = hg.Frame()
    end
    assert(frame >= ready, 'readback timeout')
    assert(hg.SavePNG(picture, output .. '/' .. name .. '.png'))
    return picture
end
local function same(a, b)
    for y = 0, 63 do for x = 0, 63 do
        local p, q = a:GetPixelRGBA(x,y), b:GetPixelRGBA(x,y)
        assert(math.abs(p.r-q.r) < .005 and math.abs(p.g-q.g) < .005 and math.abs(p.b-q.b) < .005, 'culling changed pixels')
    end end
end
local function probe()
    local native = render('native')
    assert(context.result.ok, context.result.message)
    assert(context.candidate_nodes == 3 and context.retained_nodes == 2 and context.culled_nodes == 1)
    local p = native:GetPixelRGBA(32,32)
    assert(p.g > p.r and p.r > .05, 'global sort did not combine red and green')
    context.frustum_culling = false
    same(native, render('unculled'))
    assert(context.retained_nodes == 3)
    context.frustum_culling = true
    parent:GetTransform():SetPos(hg.Vec3(10000,0,0))
    render('parent-moved'); assert(context.retained_nodes == 0 and context.culled_nodes == 3)
    parent:GetTransform():SetPos(hg.Vec3(0,0,0))
    red:GetGaussianSplat():SetOpacity(0)
    local green_only = render('opacity-zero'):GetPixelRGBA(32,32)
    assert(green_only.r < .01 and green_only.g > .1)
    red:GetGaussianSplat():SetOpacity(1)
    red:GetTransform():SetScale(hg.Vec3(1,2,1))
    render('invalid-scale'); assert(context.retained_nodes == 1)
    red:GetTransform():SetScale(hg.Vec3(1,1,1))
    local settings = context.settings; settings.max_splats = 1; context.settings = settings
    render('over-budget'); assert(not context.result.ok)
    settings.max_splats = 2097152; settings.view_limit = 3; context.settings = settings
    render('view-budget'); assert(not context.result.ok, 'transparent view reservation was ignored')
    settings.view_limit = 256; context.settings = settings
    local ortho = hg.ComputeOrthographicViewState(hg.Mat4.Identity, 4, .05, 100, hg.Vec2(1,1))
    render('unsupported-orthographic', ortho); assert(not context.result.ok)
    context.mode = hg.GSDM_Points; context.preview_max_points = 1; context.point_size = 8
    local points = render('points-orthographic', ortho)
    assert(context.result.ok and context.result.count == 2, context.result.message)
    assert(points:GetPixelRGBA(32,32).g > .9, 'point preview is missing or incorrectly depth tested')
    -- Off-center alignment catches coordinate flips hidden by center-pixel depth tests.
    green:GetGaussianSplat():SetEnabled(false)
    parent:GetTransform():SetPos(hg.Vec3(.3,.7,0))
    local function centroid(picture)
        local sum, sx, sy = 0, 0, 0
        for y = 0,63 do for x = 0,63 do
            local w = picture:GetPixelRGBA(x,y).r
            sum, sx, sy = sum+w, sx+x*w, sy+y*w
        end end
        assert(sum > 0)
        return sx/sum, sy/sum
    end
    context.mode = hg.GSDM_Native
    local nx, ny = centroid(render('offset-native'))
    context.mode = hg.GSDM_Points
    local px, py = centroid(render('offset-points'))
    assert(math.abs(nx-px)<1 and math.abs(ny-py)<1,
        string.format('native/mesh projection mismatch: native %.2f,%.2f points %.2f,%.2f', nx,ny,px,py))
    parent:GetTransform():SetPos(hg.Vec3(0,0,0))
    green:GetGaussianSplat():SetEnabled(true)
    -- Opaque mesh depth must mask both native Gaussians and debug points.
    local program = hg.LoadPipelineProgramRefFromAssets('core/shader/default.hps', resources, hg.GetForwardPipelineInfo())
    local material = hg.CreateMaterial(program, 'uDiffuseColor', hg.Vec4(0,0,1,1))
    local model = resources:AddModel('cube', hg.CreateCubeModel(hg.VertexLayoutPosFloatNormUInt8(), 1,1,1))
    hg.CreateObject(scene, hg.TranslationMat4(hg.Vec3(0,0,1)), model, {material})
    scene.environment.ambient = hg.Color(1,1,1,1)
    red:GetGaussianSplat():SetEnabled(false); green:GetGaussianSplat():SetEnabled(false)
    local mesh = render('mesh-baseline'):GetPixelRGBA(32,32)
    assert(mesh.b > .1, 'mesh baseline is missing')
    red:GetGaussianSplat():SetEnabled(true); green:GetGaussianSplat():SetEnabled(true)
    for _, mode in ipairs({hg.GSDM_Native, hg.GSDM_Points}) do
        context.mode = mode
        local mixed = render('mesh-mixed-' .. mode):GetPixelRGBA(32,32)
        assert(math.abs(mesh.r-mixed.r)<.005 and math.abs(mesh.g-mixed.g)<.005 and math.abs(mesh.b-mixed.b)<.005, 'mesh depth was lost')
    end
end
local ok, failure = xpcall(probe, debug.traceback)
hg.DestroySceneGaussianSplatRenderContext(context)
hg.DestroyFrameBuffer(fb)
resources:DestroyAll()
hg.DestroyTexture(depth); hg.DestroyTexture(readback)
hg.DestroyForwardPipeline(pipeline)
hg.RenderShutdown(); hg.DestroyWindow(win); hg.WindowSystemShutdown()
assert(ok, failure)
print('PASS Gaussian scene probe: global sort, shared assets, culling, hierarchy, opacity, validation, points, mesh depth')
