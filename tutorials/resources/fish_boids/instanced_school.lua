local hg = require("harfang")

local school = {}
local swim_speed = 3.0

-- Keep the camera, asset and simulation setup identical in both tutorials.
function school.open(title, count)
	hg.InputInit()
	hg.WindowSystemInit()
	local s = {width = 1280, height = 720, flags = hg.RF_VSync | hg.RF_MSAA4X, count = count,
		nodes = {}, fish = {}, matrices = {}, time = 0.0, steering_updates = 0, uploads = 0, paused = false, grouped = true}
	s.window = hg.RenderInit(title, s.width, s.height, s.flags)
	if not s.window or not hg.IsInstancingSupported() then
		return s, "A window and a renderer with GPU instancing support are required."
	end
	s.keyboard = hg.Keyboard()
	s.pipeline = hg.CreateForwardPipeline()
	s.resources = hg.PipelineResources()
	s.scene = hg.Scene()
	s.scene.canvas.color = hg.Color(0.025, 0.075, 0.11, 1.0)
	local camera = hg.CreateCamera(s.scene, hg.Mat4LookAt(hg.Vec3(-22, 18, -37), hg.Vec3(0, 0, 0)), 0.1, 150.0)
	s.scene:SetCurrentCamera(camera)

	-- Read the authored mesh transform and material once, in a separate scene.
	local source = hg.Scene()
	if not hg.LoadSceneFromAssets("Cartoon_Fish/fish_0.scn", source, s.resources, hg.GetForwardPipelineInfo()) then
		return s, "Could not load the cooked Cartoon_Fish scene."
	end
	source:Update(0)
	local mesh = source:GetNode("Cartoon Fish1")
	if not mesh:IsValid() then
		return s, "The Cartoon Fish1 mesh is missing."
	end
	s.mesh_local = mesh:GetWorld()
	local object = mesh:GetObject()
	s.model = s.resources:GetModel(object:GetModelRef())
	local color_map = hg.GetMaterialTexture(object:GetMaterial(0), "uBaseOpacityMap")
	local texture = s.resources:GetTexture(color_map)
	if not hg.IsValid(texture) then
		return s, "Could not load the fish color map."
	end
	s.textures = {hg.MakeUniformSetTexture("uFishColor", texture, 0)}
	s.program = hg.LoadProgramFromAssets("shaders/fish_instanced")
	if not hg.IsValidProgram(s.program) then
		return s, "Could not load shaders/fish_instanced. Compile the tutorial resources first."
	end

	math.randomseed(2026)
	for i = 1, count do
		local pos = hg.Vec3((math.random() - 0.5) * 25.0, (math.random() - 0.5) * 10.0, (math.random() - 0.5) * 18.0)
		local vel = hg.Normalize(hg.Vec3(math.random() + 0.2, math.random() - 0.5, math.random() - 0.5)) * swim_speed
		local base = (i - 1) * 6
		s.fish[base + 1], s.fish[base + 2], s.fish[base + 3] = pos.x, pos.y, pos.z
		s.fish[base + 4], s.fish[base + 5], s.fish[base + 6] = vel.x, vel.y, vel.z
		local node = s.scene:CreateNode("Fish " .. i)
		node:SetTransform(s.scene:CreateTransform())
		s.nodes[i] = node
	end
	school.advance(s, nil, 0)
	hg.ImGuiInit(16, hg.LoadProgramFromAssets("core/shader/imgui"), hg.LoadProgramFromAssets("core/shader/imgui_image"))
	s.gui = true
	return s, ""
end

function school.advance(s, steering, dt_frame)
	local dt = hg.time_to_sec_f(dt_frame)
	local fish = s.fish
	for i, node in ipairs(s.nodes) do
		local base = (i - 1) * 6
		local vx, vy, vz = fish[base + 4], fish[base + 5], fish[base + 6]
		if steering then
			local a = (i - 1) * 3
			local x, y, z = vx + steering[a + 1] * dt, vy + steering[a + 2] * dt, vz + steering[a + 3] * dt
			local length_sq = x * x + y * y + z * z
			if length_sq > 0.000001 then
				local scale = swim_speed / math.sqrt(length_sq)
				vx, vy, vz = x * scale, y * scale, z * scale
			end
		end
		local x, y, z = fish[base + 1] + vx * dt, fish[base + 2] + vy * dt, fish[base + 3] + vz * dt
		fish[base + 1], fish[base + 2], fish[base + 3] = x, y, z
		fish[base + 4], fish[base + 5], fish[base + 6] = vx, vy, vz
		local pos, vel = hg.Vec3(x, y, z), hg.Vec3(vx, vy, vz)
		local pose = hg.Mat4LookAt(pos, pos + vel)
		node:GetTransform():SetWorld(pose)
		s.matrices[i] = pose * s.mesh_local
	end
	s.time = s.time + dt
	s.scene:Update(dt_frame)
end

function school.begin_frame(s)
	if not hg.UpdateWindow(s.window) or not hg.IsWindowOpen(s.window) then
		return false
	end
	s.keyboard:Update()
	if s.keyboard:Pressed(hg.K_Space) then
		s.paused = not s.paused
	end
	local _, width, height = hg.RenderResetToWindow(s.window, s.width, s.height, s.flags)
	s.width, s.height = width, height
	return not s.keyboard:Down(hg.K_Escape)
end

function school.end_frame(s, view, dt_frame, fish_draws, worker_count)
	local _, client_width, client_height = hg.GetWindowClientSize(s.window)
	local scale = hg.Vec2(s.width / math.max(1, client_width), s.height / math.max(1, client_height))
	hg.ImGuiBeginFrame(s.width, s.height, dt_frame, hg.ReadMouse(), s.keyboard:GetState(), scale)
	hg.ImGuiSetNextWindowPos(hg.Vec2(16, 16), hg.ImGuiCond_Once)
	hg.ImGuiSetNextWindowSize(hg.Vec2(360, 0), hg.ImGuiCond_Once)
	hg.ImGuiBegin("Explicit GPU instancing", true, hg.ImGuiWindowFlags_AlwaysAutoResize | hg.ImGuiWindowFlags_NoSavedSettings)
	hg.ImGuiText(string.format("%d fish  /  %d fish draw calls", s.count, fish_draws))
	hg.ImGuiText(string.format("%d steering updates  /  %d matrix uploads", s.steering_updates, s.uploads))
	if worker_count then
		hg.ImGuiTextWrapped(string.format("%d Lua workers compute steering. Fish swim every frame at 3 units per second.", worker_count))
	else
		hg.ImGuiTextWrapped("Press B to compare one draw for the school with one draw per fish.")
	end
	hg.ImGuiText("Space: pause or resume")
	hg.ImGuiEnd()
	hg.SetViewClear(view, 0)
	hg.ImGuiEndFrame(view)
	hg.Frame()
end

function school.close(s)
	if s.gui then
		hg.ImGuiShutdown()
	end
	if s.program and hg.IsValidProgram(s.program) then
		hg.DestroyProgram(s.program)
	end
	if s.resources then
		s.scene:Clear()
		s.resources:DestroyAll()
		hg.DestroyForwardPipeline(s.pipeline)
	end
	if s.window then
		hg.RenderShutdown()
		hg.DestroyWindow(s.window)
	end
	hg.WindowSystemShutdown()
	hg.InputShutdown()
end

return school
