--!strict
-- Console output for Hitbox Plus.
local Config = require(script.Parent.Config)

local Logger = {}

local TAG = "[Hitbox Plus]"
local LINE = string.rep("━", 38)

function Logger.Banner(side: string, loadMs: number, details: { string })
	if not Config.Logs then
		return
	end
	local lines = {
		"",
		LINE,
		string.format("  Hitbox Plus v%s  |  %s", Config.Version, Config.Credit),
		string.format("  %s ready (%.1f ms)", side, loadMs),
	}
	for _, d in details do
		table.insert(lines, "  • " .. d)
	end
	table.insert(lines, LINE)
	print(table.concat(lines, "\n"))
end

function Logger.Info(fmt: string, ...: any)
	if Config.Logs then
		print(TAG, string.format(fmt, ...))
	end
end

function Logger.Debug(fmt: string, ...: any)
	if Config.Logs and Config.Verbose then
		print(TAG, "[debug]", string.format(fmt, ...))
	end
end

function Logger.Warn(fmt: string, ...: any)
	warn(TAG, string.format(fmt, ...))
end

return Logger
