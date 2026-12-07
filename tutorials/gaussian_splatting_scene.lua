-- Gaussian scene components in the classic forward pipeline.
-- Houseplant by Marcel Padilla (CC BY 4.0); see resources/gaussian_splatting/ATTRIBUTION.md.
-- Compile resources first, or use gsplat_tutorial_package / run_scene.command.
-- Left drag: orbit; wheel: dolly; right/middle drag: pan; R: reset; Escape: quit.

local hg = require("harfang")
hg.InputInit()
hg.WindowSystemInit()

local windows = package.config:sub(1, 1) == "\\"
local win = hg.RenderInit("HARFANG - Gaussian scene components", 1280, 720,
	windows and hg.RT_Direct3D11 or hg.RT_Metal)
local resources, pipeline, context
local imgui_initialized = false

local function main()
	hg.AddAssetsFolder("resources_compiled")
	resources = hg.PipelineResources()
	pipeline = hg.CreateForwardPipeline()
	context = hg.CreateSceneGaussianSplatRenderContextFromAssets("core/gaussian_splatting")
	local scene = hg.Scene()
	scene.canvas.color = hg.Color(0.025, 0.03, 0.04, 1)
	scene.environment.ambient = hg.Color(0.35, 0.35, 0.35, 1)
	scene.environment.fog_near, scene.environment.fog_far = 3.5, 9
	scene.environment.fog_color = hg.Color(0.15, 0.2, 0.25, 1)
	-- Light the mesh faces so the moving cube's depth is easy to read; no shadow pass is needed.
	hg.CreateLinearLight(scene, hg.RotationMat4(hg.Deg3(35, -35, 0)), hg.Color(0.6, 0.6, 0.6), hg.Color(0, 0, 0))

	-- One cached asset, three components. Each node has its own transform/opacity.
	local asset_path = "gaussian_splatting/source/plant.hgs"
	local model = hg.LoadGaussianSplatAssetFromAssets(asset_path, resources)
	local parent = scene:CreateNode("Plant group")
	parent:SetTransform(scene:CreateTransform())
	local function add_plant(name, position)
		local node = scene:CreateNode(name)
		-- The source is -Y up. Lua transform angles are radians (scene JSON uses degrees).
		node:SetTransform(scene:CreateTransform(position, hg.Vec3(math.pi, 0, 0)))
		node:GetTransform():SetParent(parent)
		node:SetGaussianSplat(scene:CreateGaussianSplat(model))
		return node
	end
	local left = add_plant("Left plant", hg.Vec3(-1.2, 0, 0))
	local right = add_plant("Right plant", hg.Vec3(1.2, 0, 0))
	add_plant("Off-screen plant", hg.Vec3(10000, 0, 0))
	scene:Update(0)
	if not left:GetMinMax(resources) then
		error("Cannot load " .. asset_path .. "; compile resources with assetc or rebuild gsplat_tutorial_package")
	end

	-- Ordinary opaque objects share depth with the Gaussian stage.
	local program = hg.LoadPipelineProgramRefFromAssets("core/shader/default.hps", resources, hg.GetForwardPipelineInfo())
	local cube = resources:AddModel("cube", hg.CreateCubeModel(hg.VertexLayoutPosFloatNormUInt8(), 1, 1, 1))
	local function add_box(name, position, size, color)
		local material = hg.CreateMaterial(program, "uDiffuseColor", color)
		local node = hg.CreateObject(scene, hg.TransformationMat4(position, hg.Vec3(0, 0, 0), size), cube, {material})
		node:SetName(name)
		return node
	end
	add_box("Floor", hg.Vec3(0, -1.05, 0), hg.Vec3(7, 0.1, 4), hg.Vec4(0.12, 0.15, 0.18, 1))
	local occluder = add_box("Opaque occluder", hg.Vec3(0, -0.35, 0),
		hg.Vec3(0.65, 0.65, 0.65), hg.Vec4(0.04, 0.2, 0.65, 1))
	occluder:GetTransform():SetParent(parent)

	-- The warm point light follows the cube; the cool alternative stays by the
	-- right plant. Splats use only the enabled point light with highest priority.
	local warm = hg.CreatePointLight(scene, hg.TranslationMat4(hg.Vec3(0, 0.65, -0.5)), 2.5,
		hg.Color(1, 0.35, 0.08), 0.75, hg.Color(0, 0, 0), 0, 10)
	warm:SetName("Moving warm point")
	warm:GetTransform():SetParent(occluder)
	local cool = hg.CreatePointLight(scene, hg.TranslationMat4(hg.Vec3(1.2, 0.4, -0.7)), 2.5,
		hg.Color(0.1, 0.35, 1), 0.75, hg.Color(0, 0, 0), 0, 1)
	cool:SetName("Stationary cool point")

	hg.ImGuiInit(16, hg.LoadProgramFromAssets("core/shader/imgui"), hg.LoadProgramFromAssets("core/shader/imgui_image"))
	imgui_initialized = true
	local fov = math.pi / 3
	local camera = hg.TrackballController(hg.Vec3(0, -0.1, 0), 5,
		hg.QuaternionFromEuler(0.18, 0.15, 0, hg.RO_YXZ))
	local keyboard, mouse = hg.Keyboard(), hg.Mouse()
	local width, height, was_camera_active = 0, 0, false
	local display, yaw, separation, opacity = 0, 0, 1.2, 1
	local show_occluder, enable_right = true, true
	local animate_occluder, phase = true, -math.pi / 2 - 0.45
	local preview_budget = context.preview_max_points

	while hg.IsWindowOpen(win) do
		keyboard:Update()
		mouse:Update()
		local dt = hg.TickClock()
		local focused = hg.WindowHasFocus(win)
		if focused and keyboard:Down(hg.K_Escape) then break end
		local sized, w, h = hg.GetWindowFrameBufferSize(win)
		if sized and w > 0 and h > 0 then
			if w ~= width or h ~= height then
				width, height = w, h
				hg.RenderReset(width, height, 0)
			end
			local _, client_w, client_h = hg.GetWindowClientSize(win)
			local mouse_scale = hg.Vec2(width / math.max(1, client_w), height / math.max(1, client_h))
			hg.ImGuiBeginFrame(width, height, dt, mouse:GetState(), keyboard:GetState(), mouse_scale)
			hg.ImGuiSetNextWindowPos(hg.Vec2(16, 16), hg.ImGuiCond_Once)
			hg.ImGuiSetNextWindowSize(hg.Vec2(390, 650), hg.ImGuiCond_Once)
			if hg.ImGuiBegin("Gaussian scene components") then
				local changed, value = hg.ImGuiCombo("Display", display, {"Native Gaussians", "Points (debug)"})
				display = value
				context.mode = display == 0 and hg.GSDM_Native or hg.GSDM_Points
				changed, value = hg.ImGuiCheckbox("GS fog", context.scene_fog)
				context.scene_fog = value
				changed, value = hg.ImGuiCheckbox("GS point light", context.scene_point_light)
				context.scene_point_light = value
				changed, value = hg.ImGuiSliderFloat("Light gain", context.point_light_strength, 0, 2, "%.2f")
				context.point_light_strength = value
				if hg.ImGuiButton("Switch main point light") then
					warm:GetLight():SetPriority(warm:GetLight():GetPriority() > 1 and 0 or 10)
				end
				hg.ImGuiText("GS light: " .. context.main_point_light_name)
				hg.ImGuiTextWrapped("Prototype: additive light over baked appearance, no shadows.")
				changed, value = hg.ImGuiCheckbox("Bounding-box culling", context.frustum_culling)
				context.frustum_culling = value
				changed, show_occluder = hg.ImGuiCheckbox("Opaque occluder", show_occluder)
				changed, animate_occluder = hg.ImGuiCheckbox("Animate occluder", animate_occluder)
				changed, enable_right = hg.ImGuiCheckbox("Right plant enabled", enable_right)
				changed, opacity = hg.ImGuiSliderFloat("Right opacity", opacity, 0, 1, "%.2f")
				changed, yaw = hg.ImGuiSliderFloat("Parent yaw", yaw, -180, 180, "%.0f degrees")
				changed, separation = hg.ImGuiSliderFloat("Half separation", separation, 0, 2, "%.2f")
				if display == 1 then
					changed, preview_budget = hg.ImGuiSliderInt("Points per asset", preview_budget, 1000, 100000, "%d")
					if hg.ImGuiButton("Apply point budget") then context.preview_max_points = preview_budget end
					changed, value = hg.ImGuiSliderFloat("Point radius", context.point_size, 1, 6, "%.1f px")
					context.point_size = value
					hg.ImGuiText("Opaque DC-color preview; opacity is a cutout.")
				end
				if hg.ImGuiButton("Reset camera") then camera:Reset() end
				hg.ImGuiSeparator()
				-- Statistics describe the previous submission. The distant node makes culling observable.
				hg.ImGuiText(string.format("Nodes: %d candidates / %d retained / %d culled",
					context.candidate_nodes, context.retained_nodes, context.culled_nodes))
				hg.ImGuiText(string.format("Retained source splats: %d", context.retained_splats))
				hg.ImGuiText(string.format("Submitted splats / points: %d", context.result.count))
				hg.ImGuiText("Three nodes share one Houseplant asset.")
				hg.ImGuiText("One node starts far outside the camera view.")
				if not context.result.ok and context.result.message ~= "" then
					hg.ImGuiTextWrapped(context.result.message)
				end
				hg.ImGuiText("Drag: orbit / wheel: dolly / right drag: pan")
			end
			hg.ImGuiEnd()

			parent:GetTransform():SetRot(hg.Vec3(0, hg.Deg(yaw), 0))
			left:GetTransform():SetPos(hg.Vec3(-separation, 0, 0))
			right:GetTransform():SetPos(hg.Vec3(separation, 0, 0))
			right:GetGaussianSplat():SetOpacity(opacity)
			right:GetGaussianSplat():SetEnabled(enable_right)
			-- A sinusoidal orbit crosses each plant at z=0, alternating in front and behind.
			-- Pause preserves the current phase; cap elapsed time after window stalls.
			if animate_occluder then phase = (phase + math.min(hg.time_to_sec_f(dt), 0.1) * 0.7) % (2 * math.pi) end
			occluder:GetTransform():SetPos(hg.Vec3(separation * math.sin(phase), -0.35, 0.8 * math.cos(phase)))
			if show_occluder then occluder:Enable() else occluder:Disable() end
			scene:Update(dt)

			local camera_active = focused and not hg.ImGuiWantCaptureMouse()
			if camera_active then
				if keyboard:Pressed(hg.K_R) then camera:Reset() end
				camera:Update(mouse, client_w, client_h, fov, was_camera_active)
			end
			was_camera_active = camera_active
			local view_state = hg.ComputePerspectiveViewState(camera:ComputeWorld(), fov, 0.01, 100,
				hg.ComputeAspectRatioX(width, height))

			-- C++ gathers all retained components and sorts them together between opaque/transparent passes.
			-- Keep this context across frames; it owns the Gaussian renderer and per-view scratch buffers.
			local next_view = hg.SubmitSceneToPipeline(0, scene, hg.IntRect(0, 0, width, height),
				view_state, pipeline, resources, context)
			hg.SetViewClear(next_view, 0)
			hg.ImGuiEndFrame(next_view)
			hg.Frame()
		else
			was_camera_active = false
			hg.Sleep(hg.time_from_ms(10))
		end
		hg.UpdateWindow(win)
	end
end

local ok, message = xpcall(main, debug.traceback)
if not ok then io.stderr:write(tostring(message) .. "\n") end
if imgui_initialized then hg.ImGuiShutdown() end
if context then hg.DestroySceneGaussianSplatRenderContext(context) end
if resources then resources:DestroyAll() end
if pipeline then hg.DestroyForwardPipeline(pipeline) end
hg.RenderShutdown()
hg.DestroyWindow(win)
hg.WindowSystemShutdown()
hg.InputShutdown()
if not ok then error(message) end
