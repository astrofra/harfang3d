local hg = require("harfang")

local function snapshot(nodes, velocities)
	local fish = {}
	for index, node in ipairs(nodes) do
		local offset = (index - 1) * 6 + 1
		local pos = hg.GetTranslation(node:GetWorld())
		local vel = velocities[index]
		fish[offset], fish[offset + 1], fish[offset + 2] = pos.x, pos.y, pos.z
		fish[offset + 3], fish[offset + 4], fish[offset + 5] = vel.x, vel.y, vel.z
	end
	return fish
end

local function apply_step(nodes, velocities, fish)
	-- Every root is owned by this scene and every fish index has a single result.
	for _, node in ipairs(nodes) do
		if not node:IsValid() then
			return false
		end
	end
	for index, node in ipairs(nodes) do
		local offset = (index - 1) * 6 + 1
		local pos = hg.Vec3(fish[offset], fish[offset + 1], fish[offset + 2])
		local vel = hg.Vec3(fish[offset + 3], fish[offset + 4], fish[offset + 5])
		node:GetTransform():SetWorld(hg.Mat4LookAt(pos, pos + vel))
		velocities[index] = vel
	end
	return true
end

local function percentile_95(samples)
	table.sort(samples)
	return samples[math.max(1, math.ceil(#samples * 0.95))]
end

local function average(samples)
	local total = 0.0
	for _, value in ipairs(samples) do
		total = total + value
	end
	return total / #samples
end

local function run(options, stepper)
	local scene = hg.Scene()
	local resources = hg.PipelineResources()
	local window, pipeline
	local width, height = 1280, 720
	local pipeline_info = hg.GetForwardPipelineInfo()

	-- set up the visible school or the same transform workload with no renderer
	if not options.benchmark then
		hg.InputInit()
		hg.WindowSystemInit()
		window = hg.RenderInit("Fish boids — " .. options.label, width, height, hg.RF_VSync | hg.RF_MSAA4X)
		pipeline = hg.CreateForwardPipeline()
		scene.canvas.color = hg.Color(0.025, 0.075, 0.11, 1.0)
		local camera = hg.CreateCamera(scene, hg.Mat4LookAt(hg.Vec3(-22.0, 18.0, -37.0), hg.Vec3(0.0, 0.0, 0.0)), 0.1, 150.0)
		scene:SetCurrentCamera(camera)
		hg.CreateLinearLight(scene, hg.RotationMat4(hg.Deg3(42.0, -25.0, 0.0)), hg.Color(0.8, 0.95, 1.0, 1.0), hg.Color.White, 2.0)
	end

	math.randomseed(2026)
	local nodes, velocities = {}, {}
	local failed
	for index = 1, options.count do
		local pos = hg.Vec3((math.random() - 0.5) * 25.0, (math.random() - 0.5) * 10.0, (math.random() - 0.5) * 18.0)
		local vel = hg.Normalize(hg.Vec3(math.random() + 0.2, math.random() - 0.5, math.random() - 0.5)) * 3.0
		local pose = hg.Mat4LookAt(pos, pos + vel)
		if window then
			local fish, ok = hg.CreateInstanceFromAssets(scene, pose, "Cartoon_Fish/fish_0.scn", resources, pipeline_info)
			if not ok then
				failed = "Could not load Cartoon_Fish/fish_0.scn. Compile the tutorial resources first."
				break
			end
			nodes[index] = fish
		else
			local fish = scene:CreateNode("Fish " .. index)
			fish:SetTransform(scene:CreateTransform(pos, hg.GetRotation(pose), hg.Vec3(1.0, 1.0, 1.0)))
			nodes[index] = fish
		end
		velocities[index] = vel
	end
	scene:Update(0)

	-- Capture stable data, then apply one complete batch from the scene-owning thread.
	local batch_started, pending_tick
	local tick, frames_waiting = 0, 0
	local capture_ms, batch_ms, apply_ms = {}, {}, {}
	local step_dt = 1.0 / 60.0
	local render_dt = hg.time_from_sec_f(step_dt)
	local elapsed_ms = function(start)
		return hg.time_to_sec_f(hg.time_now() - start) * 1000.0
	end
	local function submit_step()
		local start = hg.time_now()
		local fish = snapshot(nodes, velocities)
		capture_ms[#capture_ms + 1] = elapsed_ms(start)
		batch_started = hg.time_now()
		pending_tick = tick + 1
		failed = stepper.submit(nodes, {fish = fish, first = 1, last = #nodes, tick = pending_tick, dt = step_dt})
	end

	while not failed do
		if window and (not hg.UpdateWindow(window) or not hg.IsWindowOpen(window) or hg.ReadKeyboard():Key(hg.K_Escape)) then
			break
		end
		if options.benchmark and tick >= options.steps then
			break
		end
		if not pending_tick then
			submit_step()
		end

		local fish
		if not failed then
			fish, failed = stepper.poll()
		end
		if fish then
			batch_ms[#batch_ms + 1] = elapsed_ms(batch_started)
			local start = hg.time_now()
			if not apply_step(nodes, velocities, fish) then
				failed = "The school changed while a step was running"
				break
			end
			scene:Update(render_dt)
			apply_ms[#apply_ms + 1] = elapsed_ms(start)
			tick, pending_tick = pending_tick, nil
			if window and stepper.wait then
				submit_step()
			end
		elseif pending_tick then
			frames_waiting = frames_waiting + 1
		end
		if window then
			hg.SubmitSceneToPipeline(0, scene, hg.IntRect(0, 0, width, height), true, pipeline, resources)
			hg.Frame()
		elseif pending_tick and not failed then
			stepper.wait()
		end
	end

	if #batch_ms > 0 then
		local checksum = 0.0
		for index, value in ipairs(snapshot(nodes, velocities)) do
			checksum = checksum + index * value
		end
		print(string.format("boids fish=%d steps=%d checksum=%.9f capture_mean_ms=%.3f batch_mean_ms=%.3f batch_p95_ms=%.3f apply_mean_ms=%.3f pending_polls=%d",
			#nodes, tick, checksum, average(capture_ms), average(batch_ms), percentile_95(batch_ms), average(apply_ms), frames_waiting))
	end

	-- Stop the jobs before releasing the owning scene and its resources.
	stepper.close()
	scene:Clear()
	resources:DestroyAll()
	if window then
		hg.DestroyForwardPipeline(pipeline)
		hg.RenderShutdown()
		hg.DestroyWindow(window)
		hg.WindowSystemShutdown()
		hg.InputShutdown()
	end
	if failed then
		print(failed)
	end
	return not failed
end

local function options(args, label)
	local benchmark = args[1] == "--benchmark"
	local first = benchmark and 3 or 1
	return {
		label = label,
		benchmark = benchmark,
		steps = math.max(1, math.floor(tonumber(args[2]) or 120)),
		count = math.max(1, math.min(2000, math.floor(tonumber(args[first]) or 240))),
		workers = math.max(1, math.min(8, math.floor(tonumber(args[first + 1]) or 4)))
	}
end

return {run = run, options = options}
