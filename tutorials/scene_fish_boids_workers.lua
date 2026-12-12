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
local create_ranges = require("fish_boids.worker_ranges")
local stepper = create_ranges(program, options.workers)

if not demo.run(options, stepper) then
	os.exit(1)
end
