--!strict
-- Script with RunContext = Client. Starts Hitbox Plus on every player.
-- The loader enables it after moving it to ReplicatedStorage.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HitboxPlus = require(ReplicatedStorage:WaitForChild("HitboxPlus"))

HitboxPlus.Client.Start()
