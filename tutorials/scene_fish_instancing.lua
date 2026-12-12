-- Compare two ways of drawing exactly the same school. Press B while it is paused.
local hg = require("harfang")
hg.AddAssetsFolder("resources_compiled")
package.path = "resources_compiled/?.lua;" .. package.path

local school = require("fish_boids.instanced_school")
local compute_steering = require("fish_boids.step")
local count = math.max(1, math.min(2000, math.floor(tonumber(arg[1]) or 240)))
local s, error = school.open("Fish instancing", count)
local draw, buffer

-- Cache one mesh list, its shader and the fish texture. Reserve one matrix per fish.
if error == "" then
	draw, error = hg.PrepareInstancedDraw(s.model, 0, s.program, {}, s.textures, hg.ComputeRenderState(hg.BM_Opaque))
end
if error == "" then
	buffer, error = hg.CreateInstanceBuffer(count, hg.IF_Mat4)
end
if error == "" then
	local ok
	ok, error = hg.UpdateInstanceBuffer(buffer, 0, s.matrices)
	if ok then
		s.uploads = 1
	end
end

-- The scene contains a camera and transform-only fish nodes. Lua draws the geometry.
while error == "" and school.begin_frame(s) do
	local dt_frame = hg.TickClock()
	if s.keyboard:Pressed(hg.K_B) then
		s.grouped = not s.grouped
	end
	if not s.paused then
		local steering = compute_steering({fish = s.fish, first = 1, last = count, time = s.time})
		s.steering_updates = s.steering_updates + 1
		school.advance(s, steering, dt_frame)
		local ok
		ok, error = hg.UpdateInstanceBuffer(buffer, 0, s.matrices)
		if not ok then
			break
		end
		s.uploads = s.uploads + 1
	end

	local rect = hg.IntRect(0, 0, s.width, s.height)
	local next_view, passes = hg.SubmitSceneToPipeline(0, s.scene, rect, true, s.pipeline, s.resources)
	local view = hg.GetSceneForwardPipelinePassViewId(passes, hg.SFPP_Opaque)
	local fish_draws = 0
	-- A range covering the whole buffer costs one draw. Ranges of one cost count draws.
	local range_size = s.grouped and count or 1
	for first = 0, count - 1, range_size do
		local ok
		ok, error = hg.SubmitInstancedDraw(view, draw, buffer, first, range_size)
		if not ok then
			break
		end
		fish_draws = fish_draws + 1
	end
	school.end_frame(s, next_view, dt_frame, fish_draws)
end

-- Release the draw before its model, program and textures.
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
