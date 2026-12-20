--!strict
--[[
	Hitbox Plus v1.0.0 by ELITE GAME$
	Faster player replication (60 Hz) + lag-compensated server hitboxes.

	Server:  require(ReplicatedStorage.HitboxPlus).Server.Start()
	Client:  require(ReplicatedStorage.HitboxPlus).Client.Start()

	Hitbox (server):
		local players, npcs = HitboxPlus.Server.QueryBox(attacker, cframe, size, { ViewTime = viewTime })
		local players, npcs = HitboxPlus.Server.QueryRadius(attacker, position, radius, { ViewTime = viewTime })
	View time (client, send it with your attack remote):
		HitboxPlus.Client.GetViewTime()
]]
local RunService = game:GetService("RunService")

local Config = require(script.Config)

type ServerApi = typeof(require(script.Server))
type ClientApi = typeof(require(script.Client))

-- Only the side that runs the code loads it (the server half never runs on clients).
local HitboxPlus = {
	Config = Config,
	Version = Config.Version,
	Server = ((if RunService:IsServer() then require(script.Server) else nil) :: any) :: ServerApi,
	Client = ((if RunService:IsClient() then require(script.Client) else nil) :: any) :: ClientApi,
}

return HitboxPlus
