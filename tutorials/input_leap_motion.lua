-- Leap Motion hands. Hold one or two hands above the sensor, then lift them out of view.
-- Requires lua-leap-motion, the Ultraleap tracking service and compiled tutorial resources.

local hg = require("harfang")
local leap = require("leap")

local tracker <close> = leap.Tracker()
local frame = leap.FrameBuffer()
assert(tracker:start(), tracker:get_status():error_message())

assert(hg.AddAssetsFolder("resources_compiled"), "Compile the tutorial resources with assetc first")
assert(hg.IsAssetFile("cyclo/cyclo.scn"), "Missing compiled cyclo scene")
hg.InputInit()
hg.WindowSystemInit()

local res_x, res_y = 1280, 720
local flags = hg.RF_VSync | hg.RF_MSAA4X
local win = hg.RenderInit("Harfang - Leap Motion", res_x, res_y, flags)
local pipeline = hg.CreateForwardPipeline(2048)
local res = hg.PipelineResources()
local scene = hg.Scene()

-- Reuse the curved studio floor from the AAA engine scene.
assert(hg.LoadSceneFromAssets("cyclo/cyclo.scn", scene, res, hg.GetForwardPipelineInfo()))
local shader = hg.LoadPipelineProgramRefFromAssets("core/shader/default.hps", res, hg.GetForwardPipelineInfo())
local function material(color, specular)
	return hg.CreateMaterial(shader, "uDiffuseColor", color, "uSpecularColor", hg.Vec4(specular, specular, specular, 1))
end

local cyclo = scene:GetNode("cyclo")
cyclo:GetTransform():SetScale(hg.Vec3(2.5, 1, 1))
cyclo:GetObject():SetMaterial(0, material(hg.Vec4(0.055, 0.075, 0.105, 1), 0))
scene.environment.ambient = hg.Color(0.18, 0.20, 0.24)

local camera = hg.Mat4LookAt(hg.Vec3(0, 6.6, -4.4), hg.Vec3(0, 1.3, -0.3))
scene:SetCurrentCamera(hg.CreateCamera(scene, camera, 0.1, 50, hg.Deg(36)))
local spot = hg.Mat4LookAt(hg.Vec3(-1, 7.5, -1.5), hg.Vec3(0, 0, 0.4))
hg.CreateSpotLight(scene, spot, 0, hg.Deg(10), hg.Deg(36), hg.Color.White, 1, hg.Color.White, 1, 1, hg.LST_Map, 0.0001, 1, 16)

-- Two models for the whole scene. Each hand shares its objects across all its nodes.
local layout = hg.VertexLayoutPosFloatNormUInt8()
local sphere = res:AddModel("joint", hg.CreateSphereModel(layout, 0.068, 12, 24))
local cylinder = res:AddModel("bone", hg.CreateCylinderModel(layout, 0.033, 1, 20))
local function make_hand(palette)
	return {
		palette = palette, tint = 0,
		joints = {count = 0, object = scene:CreateObject(sphere, {material(palette[1], 0.45)})},
		bones = {count = 0, object = scene:CreateObject(cylinder, {material(palette[1], 0.22)})}
	}
end

local hands = {
	make_hand({hg.Vec4(0.10, 0.62, 0.60, 1), hg.Vec4(0.14, 0.39, 0.61, 1), hg.Vec4(0.34, 0.76, 0.63, 1)}),
	make_hand({hg.Vec4(0.92, 0.39, 0.21, 1), hg.Vec4(0.77, 0.23, 0.24, 1), hg.Vec4(0.95, 0.60, 0.31, 1)})
}

-- Grow each list once, then reuse the nodes as the fingers move.
local function place(parts, world)
	parts.count = parts.count + 1
	local node = parts[parts.count]
	if not node then
		node = scene:CreateNode()
		node:SetTransform(scene:CreateTransform())
		node:SetObject(parts.object)
		parts[parts.count] = node
	end
	if not node:IsEnabled() then node:Enable() end
	node:GetTransform():SetWorld(world)
end

local function joint(model, p)
	-- Leap uses metres and positive Z towards the user. One scene unit is 10 cm.
	local pos = hg.Vec3(p.x, p.y, -p.z) * 10
	place(model.joints, hg.TranslationMat4(pos))
	return pos
end

-- Cylinders run along local Y. Rotate Y onto the look direction (+Z).
local y_to_z = hg.RotationMat4(hg.Deg3(90, 0, 0))
local function link(model, a, b)
	local length = hg.Dist(a, b)
	if length < 0.0001 then return end
	local pose = hg.Mat4LookToward((a + b) * 0.5, b - a, hg.Vec3(1, 1, length))
	place(model.bones, pose * y_to_z)
end

local function draw_hand(model, hand)
	local arm = hand:get_arm()
	local wrist = arm.valid and joint(model, arm:get_next_joint())
	local knuckle
	for digit = leap.THUMB, leap.PINKY do
		local last
		for segment = leap.METACARPAL, leap.DISTAL do
			local bone = hand:get_bone(digit, segment)
			-- The thumb has a zero-length metacarpal. Share consecutive endpoints.
			if bone.valid and bone.length > 0 then
				local a = last or joint(model, bone:get_prev_joint())
				local b = joint(model, bone:get_next_joint())
				link(model, a, b)
				-- Join the bases to the wrist and the four knuckles across the palm.
				if not last and wrist and (segment == leap.METACARPAL or (digit == leap.THUMB and segment == leap.PROXIMAL)) then
					link(model, wrist, a)
				end
				if segment == leap.METACARPAL and digit ~= leap.THUMB then
					if knuckle then link(model, knuckle, b) end
					knuckle = b
				end
				last = b
			else
				last = nil
				if segment == leap.METACARPAL then knuckle = nil end
			end
		end
	end
end

-- Match continuing IDs first. The service can change the order of the two hands.
local function update_hands()
	local incoming = {}
	if frame.valid then
		for i = 0, frame.hand_count - 1 do
			local hand = frame:get_hand(i)
			incoming[hand.id] = hand
		end
	end
	for _, model in ipairs(hands) do
		model.hand = model.epoch == frame.epoch and model.hand and incoming[model.hand.id]
		if model.hand then incoming[model.hand.id] = nil end
	end
	for _, hand in pairs(incoming) do
		local index = hand.is_left and 1 or 2
		if hands[index].hand then index = 3 - index end
		local model = hands[index]
		model.hand, model.epoch = hand, frame.epoch
		model.tint = model.tint % #model.palette + 1
		local color = model.palette[model.tint]
		hg.SetMaterialValue(model.joints.object:GetMaterial(0), "uDiffuseColor", color)
		hg.SetMaterialValue(model.bones.object:GetMaterial(0), "uDiffuseColor", color)
		model.ink = {hg.MakeUniformSetValue("u_color", hg.Vec4(math.sqrt(color.x), math.sqrt(color.y), math.sqrt(color.z), 1))}
	end
	for _, model in ipairs(hands) do
		local joints, bones = model.joints.count, model.bones.count
		model.joints.count, model.bones.count = 0, 0
		if model.hand then draw_hand(model, model.hand) end
		for i = model.joints.count + 1, joints do model.joints[i]:Disable() end
		for i = model.bones.count + 1, bones do model.bones[i]:Disable() end
	end
end

-- Draw tracking information after the scene and its shadow pass.
local font = hg.LoadFontFromAssets("font/default.ttf", 24)
local font_program = hg.LoadProgramFromAssets("core/shader/font")
local text_state = hg.ComputeRenderState(hg.BM_Alpha, hg.DT_Always, hg.FC_Disabled)
local white = {hg.MakeUniformSetValue("u_color", hg.Vec4(0.9, 0.94, 1, 1))}
local function text(view, x, y, align, str, ink)
	hg.DrawText(view, font, str, font_program, "u_tex", 0, hg.Mat4.Identity, hg.Vec3(x, y, 0),
		align, hg.DTVA_Center, ink or white, {}, text_state)
end

local function overlay(view)
	hg.SetView2D(view, 0, 0, res_x, res_y, -1, 1, hg.CF_Depth, hg.Color.Black, 1, 0)
	if frame.valid then
		local count = frame.hand_count == 1 and "1 hand" or frame.hand_count .. " hands"
		text(view, 28, 32, hg.DTHA_Left, "Leap Motion   /   " .. count)
		local info = string.format("Device %d    Frame %d    Age %.1f ms", frame.device_id, frame.frame_id, frame.age_ms)
		text(view, res_x - 28, 32, hg.DTHA_Right, info)
		if frame.hand_count == 0 then
			text(view, res_x / 2, res_y / 2, hg.DTHA_Center, "Hold one or two hands above the sensor")
		end
	else
		local status = tracker:get_status()
		text(view, 28, 32, hg.DTHA_Left, "Leap Motion   /   " .. status:state_name())
		local hint = status:error_message()
		if hint == "" and status.state == leap.SERVICE_CONNECTED then hint = "Connect a Leap Motion Controller" end
		if hint == "" then hint = "Waiting for tracking data..." end
		text(view, res_x / 2, res_y / 2, hg.DTHA_Center, hint)
	end
	for i, model in ipairs(hands) do
		local hand = model.hand
		if hand then
			local info = string.format("%s   ID %d    Pinch %.2f    Grab %.2f",
				hand.is_left and "Left" or "Right", hand.id, hand.pinch_strength, hand.grab_strength)
			text(view, i == 1 and 28 or res_x - 28, res_y - 36, i == 1 and hg.DTHA_Left or hg.DTHA_Right, info, model.ink)
		end
	end
end

-- Main loop. A frame can expire even if no new sample arrived.
while not hg.ReadKeyboard():Key(hg.K_Escape) and hg.IsWindowOpen(win) do
	local dt = hg.TickClock()
	local _, w, h = hg.RenderResetToWindow(win, res_x, res_y, flags)
	res_x, res_y = w, h
	if tracker:read_latest(frame) or not frame.valid then update_hands() end
	scene:Update(dt)
	local view = hg.SubmitSceneToPipeline(0, scene, hg.IntRect(0, 0, res_x, res_y), true, pipeline, res)
	overlay(view)
	hg.Frame()
	hg.UpdateWindow(win)
end

tracker:stop()
hg.DestroyForwardPipeline(pipeline)
res:DestroyAll()
hg.RenderShutdown()
hg.DestroyWindow(win)
