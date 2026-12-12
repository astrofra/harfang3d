-- Attach a Lua behaviour to two nodes. Press Space to change the left cube's pulse rate.

hg = require("harfang")

hg.InputInit()
hg.WindowSystemInit()

res_x, res_y = 1280, 720
win = hg.RenderInit("Lua node callbacks (Space changes the left cube)", res_x, res_y, hg.RF_VSync | hg.RF_MSAA4X)

hg.AddAssetsFolder("resources_compiled")

pipeline = hg.CreateForwardPipeline()
res = hg.PipelineResources()

-- create models and materials
vtx_layout = hg.VertexLayoutPosFloatNormUInt8()
cube_size = hg.Vec3(1.0, 1.0, 1.0)
ground_size = hg.Vec3(8.0, 0.2, 5.0)
cube_ref = res:AddModel("cube", hg.CreateCubeModel(vtx_layout, cube_size.x, cube_size.y, cube_size.z))
ground_ref = res:AddModel("ground", hg.CreateCubeModel(vtx_layout, ground_size.x, ground_size.y, ground_size.z))

shader = hg.LoadPipelineProgramRefFromAssets("core/shader/default.hps", res, hg.GetForwardPipelineInfo())
cube_mat = hg.CreateMaterial(shader, "uDiffuseColor", hg.Vec4(0.1, 0.5, 0.9, 1.0), "uSpecularColor", hg.Vec4(0.1, 0.1, 0.1, 1.0))
ground_mat = hg.CreateMaterial(shader, "uDiffuseColor", hg.Vec4(0.25, 0.28, 0.32, 1.0), "uSpecularColor", hg.Vec4(0.0, 0.0, 0.0, 1.0))

-- create the scene
scene = hg.Scene()
cam = hg.CreateCamera(scene, hg.Mat4LookAt(hg.Vec3(-4.0, 3.6, -7.0), hg.Vec3(0.0, 1.3, 0.0)), 0.01, 100.0)
scene:SetCurrentCamera(cam)
hg.CreateLinearLight(scene, hg.RotationMat4(hg.Deg3(40.0, -30.0, 0.0)), hg.Color(1.0, 1.0, 1.0), hg.Color(1.0, 1.0, 1.0), 2.0)

left_cube = hg.CreatePhysicCube(scene, cube_size, hg.TranslationMat4(hg.Vec3(-1.3, 2.5, 0.0)), cube_ref, {cube_mat}, 1.0)
left_cube:SetName("Left cube")
right_cube = hg.CreatePhysicCube(scene, cube_size, hg.TranslationMat4(hg.Vec3(1.3, 4.0, 0.0)), cube_ref, {cube_mat}, 1.0)
right_cube:SetName("Right cube")
ground = hg.CreatePhysicCube(scene, ground_size, hg.TranslationMat4(hg.Vec3(0.0, -0.1, 0.0)), ground_ref, {ground_mat}, 0.0)
ground:SetName("Ground")

-- each Script component gets its own Lua environment, even with the same asset path
script_path = "scene_lua_callbacks/cube.lua"
left_script = scene:CreateScript(script_path)
right_script = scene:CreateScript(script_path)
left_cube:SetScript(0, left_script)
right_cube:SetScript(0, right_script)

-- sync the scene once to load the scripts, dispatch OnAttachToNode, and create the bodies
lua_vm = hg.SceneLuaVM()
physics = hg.ScenePhysics()
clocks = hg.SceneClocks()
hg.SceneSyncToSystemsFromAssets(scene, physics, lua_vm)

-- the physics update needs a contacts object and tracking on the scripted nodes
physics:NodeStartTrackingCollisionEvents(left_cube, hg.CETM_EventAndContacts)
physics:NodeStartTrackingCollisionEvents(right_cube, hg.CETM_EventAndContacts)
contacts = physics:CollectCollisionEvents(scene)
physics_step = hg.time_from_sec_f(1.0 / 60.0)

-- main loop
keyboard = hg.Keyboard()
default_pulse_hz = lua_vm:GetScriptValue(left_script, "pulse_hz")
pulse_hz = default_pulse_hz

while not keyboard:Down(hg.K_Escape) and hg.IsWindowOpen(win) do
	keyboard:Update()
	dt = hg.TickClock()

	if keyboard:Pressed(hg.K_Space) then
		if pulse_hz == default_pulse_hz then
			pulse_hz = default_pulse_hz * 4.0
		else
			pulse_hz = default_pulse_hz
		end
		-- this changes the left attachment's runtime value and dispatches OnSetScriptValue
		lua_vm:SetScriptValue(left_script, "pulse_hz", pulse_hz)
	end

	hg.SceneUpdateSystems(scene, clocks, dt, physics, contacts, physics_step, 4, lua_vm)
	hg.SubmitSceneToPipeline(0, scene, hg.IntRect(0, 0, res_x, res_y), true, pipeline, res)

	hg.Frame()
	hg.UpdateWindow(win)
end

-- shutdown
hg.SceneClearSystems(scene, physics, lua_vm)
res:DestroyAll()
hg.DestroyForwardPipeline(pipeline)
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
hg.InputShutdown()
