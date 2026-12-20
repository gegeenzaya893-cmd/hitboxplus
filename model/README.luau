--!strict
--[[
	Hitbox Plus v1.0.0 by ELITE GAME$
	60 Hz player replication + lag-compensated server hitboxes.

	INSTALL
	  Put this model in Workspace and press Play. Done.
	  (Loader > AUTO_SETUP = false if you want to place things yourself.)

	USE IT IN YOUR WEAPONS
	  Client:  remote:FireServer(HitboxPlus.Client.GetViewTime())
	  Server:  local players, npcs = HitboxPlus.Server.QueryBox(player, cframe, size, { ViewTime = viewTime })
	  Full example: Loader > INSTALL_EXAMPLE = true adds a Punch tool.

	SETTINGS
	  HitboxPlus > Config. TestingMode = true gives a test panel:
	  H = switch to Roblox default, J = show hitboxes.

	UPDATES / DOCS
	  github.com/gegeenzaya893-cmd/hitboxplus
	  Creator Store: https://create.roblox.com/store/asset/93711385938812
	  Turn on Game Settings > Security > Allow HTTP Requests to get update notices.

	License: Apache-2.0. Keep the credit if you share a modified copy.
]]
return nil
