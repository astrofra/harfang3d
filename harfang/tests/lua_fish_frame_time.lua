-- Run from the cooked tutorials directory with either instancing tutorial as arg[1].
local tutorial = assert(arg[1])
local hg = require("harfang")
package.path = "resources_compiled/?.lua;" .. package.path
local school = require("fish_boids.instanced_school")
local begin_frame, end_frame = school.begin_frame, school.end_frame
local frame, frames_with_motion, updates_without_new_steering = 0, 0, 0
local x, y, z, previous_updates, dt_frame
local upload, uploads = hg.UpdateInstanceBuffer, 0
function hg.UpdateInstanceBuffer(...)
	local ok, diagnostic = upload(...)
	assert(ok, diagnostic)
	uploads = uploads + 1
	return ok, diagnostic
end

-- Make collection span four rendered frames even on a fast test machine.
local create_ranges = require("fish_boids.worker_ranges")
package.loaded["fish_boids.worker_ranges"] = function(...)
	local jobs = create_ranges(...)
	local poll = jobs.poll
	function jobs.poll()
		if frame % 4 == 0 then
			return poll()
		end
	end
	return jobs
end

function school.begin_frame(s)
	if frame == 30 or not begin_frame(s) then
		return false
	end
	frame = frame + 1
	s.paused = frame >= 11 and frame <= 15
	dt_frame = hg.time_from_ms(frame % 2 == 0 and 33 or 10)
	x, y, z = s.fish[1], s.fish[2], s.fish[3]
	previous_updates = s.steering_updates
	return true
end

hg.TickClock = function() return dt_frame end
function school.end_frame(s, view, gui_dt, draws, workers)
	local dx, dy, dz = s.fish[1] - x, s.fish[2] - y, s.fish[3] - z
	local expected = s.paused and 0 or 3 * hg.time_to_sec_f(dt_frame)
	assert(math.abs(math.sqrt(dx * dx + dy * dy + dz * dz) - expected) < 0.00001)
	assert(gui_dt == dt_frame and draws == 1)
	if not s.paused then
		frames_with_motion = frames_with_motion + 1
		if workers and s.steering_updates == previous_updates then
			updates_without_new_steering = updates_without_new_steering + 1
		end
	end
	assert(uploads == frames_with_motion + 1 and s.uploads == uploads)
	if workers and frame == 30 then
		assert(s.steering_updates > 0 and updates_without_new_steering > 0)
	end
	end_frame(s, view, gui_dt, draws, workers)
end

arg = {"96", "4"}
dofile(tutorial)
assert(frames_with_motion == 25)
print("Fish frame time and pause checks passed")
