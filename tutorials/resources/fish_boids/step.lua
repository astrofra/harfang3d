-- Compute steering for one range of the school. Fixed-step callers also integrate it here.

local perception = 5.0
local separation = 1.4
local perception_sq = perception * perception
local separation_sq = separation * separation
local speed = 3.0

local function steer_inside(position, velocity, extent)
	local predicted = position + velocity * 1.5
	local margin = extent - 3.0
	if predicted > margin then
		return (margin - predicted) * 0.8
	end
	if predicted < -margin then
		return (-margin - predicted) * 0.8
	end
	return 0.0
end

return function(input)
	local fish = input.fish
	local dt = input.dt
	local wander_phase = input.time and input.time * 2.1 or input.tick * 0.035
	local output = {}
	local out = 1

	for first = input.first, input.last do
		local base = (first - 1) * 6 + 1
		local x, y, z = fish[base], fish[base + 1], fish[base + 2]
		local vx, vy, vz = fish[base + 3], fish[base + 4], fish[base + 5]
		local center_x, center_y, center_z = 0.0, 0.0, 0.0
		local align_x, align_y, align_z = 0.0, 0.0, 0.0
		local apart_x, apart_y, apart_z = 0.0, 0.0, 0.0
		local neighbors = 0

		-- Every fish observes the same snapshot. Distances are tested before reading the other velocity.
		for other = 1, #fish, 6 do
			local dx, dy, dz = fish[other] - x, fish[other + 1] - y, fish[other + 2] - z
			local distance_sq = dx * dx + dy * dy + dz * dz
			if distance_sq > 0.0 and distance_sq < perception_sq then
				neighbors = neighbors + 1
				center_x, center_y, center_z = center_x + dx, center_y + dy, center_z + dz
				align_x = align_x + fish[other + 3]
				align_y = align_y + fish[other + 4]
				align_z = align_z + fish[other + 5]
				if distance_sq < separation_sq then
					local weight = 1.0 / math.max(distance_sq, 0.04)
					apart_x, apart_y, apart_z = apart_x - dx * weight, apart_y - dy * weight, apart_z - dz * weight
				end
			end
		end

		-- Stable wander gives every fish its own steering phase in either execution mode.
		local phase = first * 2.399963 + wander_phase
		local ax = apart_x * 0.9 + math.sin(phase) * 0.25 + steer_inside(x, vx, 19.0)
		local ay = apart_y * 0.9 + math.sin(phase * 0.7) * 0.18 + steer_inside(y, vy, 8.0)
		local az = apart_z * 0.9 + math.cos(phase) * 0.25 + steer_inside(z, vz, 14.0)
		if neighbors > 0 then
			local average = 1.0 / neighbors
			ax = ax + center_x * average * 0.3 + (align_x * average - vx) * 0.8
			ay = ay + center_y * average * 0.3 + (align_y * average - vy) * 0.8
			az = az + center_z * average * 0.3 + (align_z * average - vz) * 0.8
		end

		if dt then
			vx, vy, vz = vx + ax * dt, vy + ay * dt, vz + az * dt
			local velocity_sq = vx * vx + vy * vy + vz * vz
			if velocity_sq > 0.000001 then
				local scale = speed / math.sqrt(velocity_sq)
				vx, vy, vz = vx * scale, vy * scale, vz * scale
			else
				vx, vy, vz = speed, 0.0, 0.0
			end
			output[out], output[out + 1], output[out + 2] = x + vx * dt, y + vy * dt, z + vz * dt
			output[out + 3], output[out + 4], output[out + 5] = vx, vy, vz
			out = out + 6
		else
			-- The interactive renderer integrates these accelerations at its own frame rate.
			output[out], output[out + 1], output[out + 2] = ax, ay, az
			out = out + 3
		end
	end

	return output
end
