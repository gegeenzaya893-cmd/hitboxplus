--!strict
-- Script in ServerScriptService. Starts Hitbox Plus on the server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HitboxPlus = require(ReplicatedStorage:WaitForChild("HitboxPlus"))

HitboxPlus.Server.Start()
