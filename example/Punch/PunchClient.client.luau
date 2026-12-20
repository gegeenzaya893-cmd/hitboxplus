--!strict
-- Example punch (optional). LocalScript inside the Punch tool.
-- Tool.Activated covers mouse, touch and gamepad.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HitboxPlus = require(ReplicatedStorage:WaitForChild("HitboxPlus"))
local remote = ReplicatedStorage:WaitForChild("HitboxPlusPunch") :: RemoteEvent

local tool = script.Parent :: Tool
local COOLDOWN = 0.45
local last = 0

tool.Activated:Connect(function()
	local now = os.clock()
	if now - last < COOLDOWN then
		return
	end
	last = now
	-- send when we saw the others so the server can rewind to that moment
	remote:FireServer(HitboxPlus.Client.GetViewTime())
end)
