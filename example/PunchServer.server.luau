--!strict
-- Example punch (optional). Script in ServerScriptService.
-- Same pattern works for swords, slaps, etc.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HitboxPlus = require(ReplicatedStorage:WaitForChild("HitboxPlus"))

local DAMAGE = 10
local COOLDOWN = 0.45 -- seconds, enforced by the server
local HITBOX_SIZE = Vector3.new(5, 5, 5)
local HITBOX_OFFSET = CFrame.new(0, 0, -3.5) -- in front of the attacker

local remote = Instance.new("RemoteEvent")
remote.Name = "HitboxPlusPunch"
remote.Parent = ReplicatedStorage

local lastPunch: { [Player]: number } = {}

remote.OnServerEvent:Connect(function(player: Player, viewTime: unknown)
	-- viewTime gets clamped by Hitbox Plus, a fake one can't rewind further
	if type(viewTime) ~= "number" then
		return
	end
	local now = os.clock()
	if now - (lastPunch[player] or 0) < COOLDOWN then
		return
	end
	lastPunch[player] = now

	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not hum or hum.Health <= 0 or not hum.RootPart then
		return
	end

	-- hitbox in front of the attacker's latest (server-checked) position
	local origin = HitboxPlus.Server.GetCFrame(player) or hum.RootPart.CFrame
	local hitCF = origin * HITBOX_OFFSET
	local players, npcs = HitboxPlus.Server.QueryBox(player, hitCF, HITBOX_SIZE, {
		ViewTime = viewTime,
		IncludeNPCs = true,
	})

	for _, target in players do
		local tChar = target.Character
		local tHum = if tChar then tChar:FindFirstChildOfClass("Humanoid") else nil
		if tHum then
			tHum:TakeDamage(DAMAGE)
		end
	end
	for _, model in npcs do
		local nHum = model:FindFirstChildOfClass("Humanoid")
		if nHum and model ~= char then
			nHum:TakeDamage(DAMAGE)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastPunch[player] = nil
end)
