-- Node behaviour loaded by SceneLuaVM. The VM provides hg to the script.

-- @harfang version 1
-- @harfang param {"name":"pulse_hz","type":"float","default":1.0,"label":"Pulse rate","min":0.1,"max":10.0,"step":0.1,"description":"Cycles per second."}

local node_name
local landed = false
local pulse_phase = 0.0

function OnAttachToNode(node)
	-- keep the name for logging after the attachment ends
	node_name = node:GetName()
	print("OnAttachToNode: " .. node_name)
end

function OnCollision(node, other, contacts)
	-- report the first contact since this callback can run while the bodies are touching
	if not landed then
		landed = true
		print("OnCollision: " .. node:GetName() .. " hit " .. other:GetName() .. " (" .. contacts:size() .. " contacts)")
	end
end

function OnUpdate(node, dt)
	pulse_phase = pulse_phase + 2.0 * math.pi * pulse_hz * hg.time_to_sec_f(dt)
	local pulse = (1.0 + math.sin(pulse_phase)) * 0.5
	local color = hg.Vec4(0.06, 0.25 + 0.5 * pulse, 0.8, 1.0)

	if landed then
		color = hg.Vec4(0.8, 0.25 + 0.5 * pulse, 0.06, 1.0)
	end

	local material = node:GetObject():GetMaterial(0)
	hg.SetMaterialValue(material, "uDiffuseColor", color)
end

function OnSetScriptValue(name)
	if name == "pulse_hz" then
		print("OnSetScriptValue: " .. (node_name or "Cube") .. " pulse_hz = " .. tostring(pulse_hz))
	end
end

function OnDestroy()
	if node_name then
		print("OnDestroy: " .. node_name)
	end
end
