--!strict
--[[
	Hitbox Plus loader

	AUTO SETUP: leave this model in Workspace and press Play. Everything is put
	in the right place for you and Hitbox Plus starts on the server and every client.

	MANUAL SETUP: set AUTO_SETUP = false, then:
	  1. HitboxPlus        -> ReplicatedStorage
	  2. HitboxPlusClient  -> ReplicatedStorage, tick Enabled
	  3. This Loader       -> ServerScriptService (it will only start the server)
	Settings live in HitboxPlus > Config.
]]
local AUTO_SETUP = true
local INSTALL_EXAMPLE = false -- true = also adds the Punch test tool

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPack = game:GetService("StarterPack")

local model = script.Parent

local function startServer()
	local module = ReplicatedStorage:WaitForChild("HitboxPlus", 10)
	if not module or not module:IsA("ModuleScript") then
		warn("[Hitbox Plus] HitboxPlus was not found in ReplicatedStorage.")
		return
	end
	local HitboxPlus = (require :: any)(module)
	HitboxPlus.Server.Start()
end

if not AUTO_SETUP then
	if script.Parent == ServerScriptService then
		startServer()
	end
	return
end

if ReplicatedStorage:FindFirstChild("HitboxPlus") then
	warn("[Hitbox Plus] Already installed in ReplicatedStorage, auto setup skipped.")
	return
end

local module = model:FindFirstChild("HitboxPlus")
local client = model:FindFirstChild("HitboxPlusClient")
if not module or not client or not client:IsA("Script") then
	warn("[Hitbox Plus] Model is incomplete. Download it again from the Creator Store.")
	return
end

module.Parent = ReplicatedStorage
client.Parent = ReplicatedStorage
client.Enabled = true -- RunContext = Client: runs on every player, also ones already in game

local example = model:FindFirstChild("Example")
if INSTALL_EXAMPLE and example then
	local punchServer = example:FindFirstChild("PunchServer")
	local punch = example:FindFirstChild("Punch")
	if punchServer and punchServer:IsA("Script") then
		punchServer.Parent = ServerScriptService
		punchServer.Enabled = true
	end
	if punch then
		for _, player in Players:GetPlayers() do
			local backpack = player:FindFirstChildOfClass("Backpack")
			if backpack then
				punch:Clone().Parent = backpack
			end
		end
		punch.Parent = StarterPack
	end
end

-- keep this script alive (it owns the server connections) but clean up Workspace
script.Parent = ServerScriptService
model:Destroy()

startServer()
