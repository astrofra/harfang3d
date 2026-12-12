-- Run with the Lua module on package.cpath and cooked tutorial assets in arg[1].
local hg = require("harfang")
local assets = assert(arg[1])
hg.AddAssetsFolder(assets)
package.path = assets .. "/?.lua;" .. package.path
local school = require("fish_boids.instanced_school")
local count = 160
local s, error = school.open("Instancing readback probe", count)
assert(error == "", error)
local draw, buffer

local function probe()
	local state = hg.ComputeRenderState(hg.BM_Opaque)
	local ordinary = hg.LoadProgramFromAssets("core/shader/imgui")
	local _, diagnostic = hg.PrepareInstancedDraw(s.model, 0, ordinary, {}, {}, state)
	assert(diagnostic ~= "")
	hg.DestroyProgram(ordinary)
	_, diagnostic = hg.PrepareInstancedDraw(s.model, 1, s.program, {}, s.textures, state)
	assert(diagnostic ~= "")
	draw, diagnostic = hg.PrepareInstancedDraw(s.model, 0, s.program, {}, s.textures, state)
	assert(diagnostic == "", diagnostic)
	buffer, diagnostic = hg.CreateInstanceBuffer(count, hg.IF_Mat4)
	assert(diagnostic == "", diagnostic)
	_, diagnostic = hg.CreateInstanceBuffer(0, hg.IF_Mat4)
	assert(diagnostic ~= "")
	assert(not hg.SubmitInstancedDraw(0, draw, buffer, 0, 1))
	assert(hg.SubmitInstancedDraw(0, draw, buffer, count, 0))
	assert(not hg.UpdateInstanceBuffer(buffer, 1, s.matrices))
	assert(not pcall(hg.UpdateInstanceBuffer, buffer, 0, {[1] = s.matrices[1], [3] = s.matrices[3]}))
	assert(hg.UpdateInstanceBuffer(buffer, count - 1, {s.matrices[count]}))
	assert(not hg.SubmitInstancedDraw(0, draw, buffer, 0, count))
	assert(hg.UpdateInstanceBuffer(buffer, 0, {table.unpack(s.matrices, 1, count - 1)}))
	assert(not hg.SubmitInstancedDraw(65535, draw, buffer, 0, 1))
	assert(not hg.SubmitInstancedDraw(0, draw, buffer, count, 1))

	local width, height = 320, 180
	local color = hg.CreateTexture(width, height, "instance-color", hg.TF_RenderTarget, hg.TF_RGBA8)
	local depth = hg.CreateTexture(width, height, "instance-depth", hg.TF_RenderTarget, hg.TF_D24)
	local target = hg.CreateFrameBuffer(color, depth, "instance-target")
	local ref = s.resources:AddTexture("instance-color", color)
	local readback = hg.CreateTexture(width, height, "instance-readback", hg.TF_ReadBack | hg.TF_BlitDestination, hg.TF_RGBA8)

	local function capture(first, length, stride, group)
		local rect = hg.IntRect(0, 0, width, height)
		local next_view, passes = hg.SubmitSceneToPipeline(0, s.scene, rect, true, s.pipeline, s.resources, target.handle)
		local view = hg.GetSceneForwardPipelinePassViewId(passes, hg.SFPP_Opaque)
		for offset = first, first + length - 1, stride do
			assert(hg.SubmitInstancedDraw(view, draw, buffer, offset, math.min(stride, first + length - offset), group))
		end
		local picture = hg.Picture(width, height, hg.PF_RGBA32)
		local ready = hg.CaptureTexture(next_view, s.resources, ref, readback, picture)
		local frame = hg.Frame()
		while frame < ready do
			frame = hg.Frame()
		end
		local rows = {}
		for y = 0, height - 1 do
			local pixels = {}
			for x = 0, width - 1 do
				pixels[x + 1] = string.pack("<I4", hg.ColorToABGR32(picture:GetPixelRGBA(x, y)))
			end
			rows[y + 1] = table.concat(pixels)
		end
		return table.concat(rows), picture
	end

	local identity = hg.Mat4.Identity
	local empty = capture(0, 0, 1, identity)
	local grouped, picture = capture(0, count, count, identity)
	assert(grouped ~= empty, "The school did not produce visible geometry")
	if arg[2] then
		assert(hg.SavePNG(picture, arg[2]))
	end
	assert(capture(0, count, 1, identity) == grouped, "Individual and grouped fish differ")
	assert(capture(0, count, count, identity) == grouped, "Instance data did not persist")
	local tail = capture(count - 1, 1, 1, identity)
	assert(tail ~= empty and tail ~= grouped, "Invalid instance range offset")
	local shift = hg.TranslationMat4(hg.Vec3(4, 0, 0))
	local moved = capture(count - 1, 1, 1, shift)
	assert(moved ~= tail)
	assert(hg.UpdateInstanceBuffer(buffer, count - 1, {shift * s.matrices[count]}))
	assert(capture(count - 1, 1, 1, identity) == moved, "Partial upload or group transform failed")
	hg.DestroyFrameBuffer(target)
	hg.DestroyTexture(depth)
	hg.DestroyTexture(readback)
end

local ok, failure = xpcall(probe, debug.traceback)
if draw then
	hg.DestroyInstancedDraw(draw)
	if buffer then
		assert(not hg.SubmitInstancedDraw(0, draw, buffer, 0, 1))
	end
	hg.DestroyInstancedDraw(draw)
end
if buffer then
	hg.DestroyInstanceBuffer(buffer)
	assert(not hg.UpdateInstanceBuffer(buffer, 0, {}))
end
local surviving = hg.CreateInstanceBuffer(1, hg.IF_Mat4)
school.close(s)
assert(not hg.UpdateInstanceBuffer(surviving, 0, {}))
hg.DestroyInstanceBuffer(surviving)
assert(ok, failure)
print("Instancing GPU readback and range checks passed")
