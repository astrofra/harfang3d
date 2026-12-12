-- Publish a complete school from Lua workers and draw its cached matrices every frame.
local hg = require("harfang")
hg.AddAssetsFolder("resources_compiled")
package.path = "resources_compiled/?.lua;" .. package.path

local school = require("fish_boids.instanced_school")
local create_ranges = require("fish_boids.worker_ranges")
local count = math.max(1, math.min(2000, math.floor(tonumber(arg[1]) or 240)))
local worker_count = math.max(1, math.min(8, math.floor(tonumber(arg[2]) or 4)))
local program = hg.LoadLuaJobProgramFromAssets("fish_boids/step.lua")
if not program:IsValid() then
	print("Could not load the fish boids job. Compile the tutorial resources first.")
	os.exit(1)
end
local jobs = create_ranges(program, worker_count)
local s, error = school.open("Fish instancing with Lua workers", count)
local draw, buffer

-- The scene thread owns both GPU resources and uploads the initial pose.
if error == "" then
	draw, error = hg.PrepareInstancedDraw(s.model, 0, s.program, {}, s.textures, hg.ComputeRenderState(hg.BM_Opaque))
end
if error == "" then
	buffer, error = hg.CreateInstanceBuffer(count, hg.IF_Mat4)
end
if error == "" then
	local ok
	ok, error = hg.UpdateInstanceBuffer(buffer, 0, s.matrices)
end

local pending = false
while error == "" and school.begin_frame(s) do
	if pending then
		-- poll() returns the merged numeric array once every disjoint range is ready.
		local fish, job_error = jobs.poll()
		if job_error then
			error = job_error
			break
		end
		if fish then
			pending = false
			school.apply(s, fish)
			local ok
			ok, error = hg.UpdateInstanceBuffer(buffer, 0, s.matrices)
			if not ok then
				break
			end
			s.tick = s.tick + 1
		end
	end
	if not pending and not s.paused then
		-- Each job receives a copy of the snapshot and is owned by its first fish.
		local job_error = jobs.submit(s.nodes, {fish = s.fish, tick = s.tick + 1, dt = 1.0 / 60.0})
		if job_error then
			error = job_error
			break
		end
		pending = true
	end

	-- A pending batch can span several frames. Each draws the previous complete buffer.
	local rect = hg.IntRect(0, 0, s.width, s.height)
	local next_view, passes = hg.SubmitSceneToPipeline(0, s.scene, rect, true, s.pipeline, s.resources)
	local view = hg.GetSceneForwardPipelinePassViewId(passes, hg.SFPP_Opaque)
	local ok
	ok, error = hg.SubmitInstancedDraw(view, draw, buffer, 0, count)
	if not ok then
		break
	end
	school.end_frame(s, next_view, 1, worker_count)
end

-- Stop outstanding jobs before releasing the owning scene.
jobs.close()
if draw then
	hg.DestroyInstancedDraw(draw)
end
if buffer then
	hg.DestroyInstanceBuffer(buffer)
end
school.close(s)
if error ~= "" then
	print(error)
	os.exit(1)
end
