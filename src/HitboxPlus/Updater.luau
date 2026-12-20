--!strict
-- Server only. Reads version.json from GitHub once on start and prints a
-- notice when a newer version is out.
-- Needs Game Settings > Security > Allow HTTP Requests.
local HttpService = game:GetService("HttpService")

local Config = require(script.Parent.Config)
local Logger = require(script.Parent.Logger)

local Updater = {}

local URL = "https://raw.githubusercontent.com/gegeenzaya893-cmd/hitboxplus/main/version.json"
local RELEASES = "github.com/gegeenzaya893-cmd/hitboxplus/releases"
local MAX_BODY = 4096

local function parts(version: string): { number }
	local out: { number } = {}
	for n in string.gmatch(version, "%d+") do
		table.insert(out, tonumber(n) or 0)
	end
	return out
end

-- true when `latest` is a higher version than `current` ("1.2.0" > "1.1.9")
function Updater.IsNewer(latest: string, current: string): boolean
	local a, b = parts(latest), parts(current)
	for i = 1, math.max(#a, #b) do
		local x, y = a[i] or 0, b[i] or 0
		if x ~= y then
			return x > y
		end
	end
	return false
end

function Updater.Check()
	if not Config.CheckForUpdates then
		return
	end
	local ok, body = pcall(HttpService.GetAsync, HttpService, URL, true)
	if not ok then
		Logger.Info("Update check skipped (turn on Game Settings > Security > Allow HTTP Requests)")
		return
	end
	if type(body) ~= "string" or #body > MAX_BODY then
		return
	end
	local decoded, data = pcall(HttpService.JSONDecode, HttpService, body)
	if not decoded or type(data) ~= "table" then
		return
	end
	local latest = data.latest
	if type(latest) ~= "string" or #latest > 20 then
		return
	end
	if Updater.IsNewer(latest, Config.Version) then
		Logger.Warn("Update available: v%s (you have v%s) -> %s", latest, Config.Version, RELEASES)
	else
		Logger.Info("Up to date (v%s)", Config.Version)
	end
end

return table.freeze(Updater)
