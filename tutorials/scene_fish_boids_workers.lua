-- Simulate a school of fish using a batch of Lua worker jobs.

local hg = require("harfang")
hg.AddAssetsFolder("resources_compiled")
package.path = "resources_compiled/?.lua;" .. package.path

local demo = require("fish_boids.demo")
local options = demo.options(arg, "Lua workers")
local program = hg.LoadLuaJobProgramFromAssets("fish_boids/step.lua")
if not program:IsValid() then
	print("Could not load fish_boids/step.lua. Compile the tutorial resources first.")
	os.exit(1)
end
local jobs = hg.LuaJobs(options.workers)
local ranges, remaining = {}, 0

local stepper = {}

-- All ranges read the same positions and velocities. Each range owns disjoint output indices.
function stepper.submit(nodes, input)
	ranges, remaining = {}, 0
	local count = math.min(#nodes, jobs:GetWorkerCount())
	for index = 1, count do
		local first = math.floor((index - 1) * #nodes / count) + 1
		local last = math.floor(index * #nodes / count)
		local job_input = {fish = input.fish, first = first, last = last, tick = input.tick, dt = input.dt}
		-- Tie this result to its first fish's lifetime. The worker receives only job_input.
		local handle, error = jobs:SubmitForNode(nodes[first], -1, program, job_input, 5000)
		if handle == 0 then
			return error
		end
		ranges[index] = {handle = handle, first = first}
		remaining = remaining + 1
	end
end

-- Keep drawing the previous complete school while ranges finish.
function stepper.poll()
	for _, range in ipairs(ranges) do
		if not range.result then
			local status, result, error = jobs:Poll(range.handle)
			if status == "completed" then
				range.result = result
				remaining = remaining - 1
			elseif status ~= "queued" and status ~= "running" then
				return nil, "Fish job " .. status .. " " .. error
			end
		end
	end
	if remaining > 0 then
		return nil
	end

	-- Merge in range order so finish order cannot change the simulation.
	local fish = {}
	for _, range in ipairs(ranges) do
		table.move(range.result, 1, #range.result, (range.first - 1) * 6 + 1, fish)
	end
	return fish
end

function stepper.wait()
	-- Only the headless timing loop waits between polls.
	jobs:WaitForResult()
end

function stepper.progress()
	local total = #ranges
	return total - remaining, total
end

function stepper.close()
	print("peak Lua workers " .. jobs:GetPeakRunning())
	jobs:Close()
end

if not demo.run(options, stepper) then
	os.exit(1)
end
