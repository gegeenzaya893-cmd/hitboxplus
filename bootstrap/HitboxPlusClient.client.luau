--!strict
-- LocalScript in StarterPlayer > StarterPlayerScripts. Starts Hitbox Plus on the client.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HitboxPlus = require(ReplicatedStorage:WaitForChild("HitboxPlus"))

HitboxPlus.Client.Start()
