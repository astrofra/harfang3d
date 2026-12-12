-- Simulate and draw a school of fish on the scene-owning thread.

local hg = require("harfang")
hg.AddAssetsFolder("resources_compiled")
package.path = "resources_compiled/?.lua;" .. package.path

local demo = require("fish_boids.demo")
local step = require("fish_boids.step")
local result

-- One Lua call computes the entire range from the snapshot.
local stepper = {
	submit = function(nodes, input)
		result = step(input)
	end,
	poll = function()
		local completed = result
		result = nil
		return completed
	end,
	close = function()
	end
}

if not demo.run(demo.options(arg, "serial"), stepper) then
	os.exit(1)
end
