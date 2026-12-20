--!strict
-- Hitbox Plus client: uploads your character at 60 Hz and renders everyone
-- else from the 60 Hz stream with adaptive interpolation.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Codec = require(script.Parent.Codec)
local Config = require(script.Parent.Config)
local Logger = require(script.Parent.Logger)

local Client = {}

-- TESTING hook, set by TestTools: runs after every render step
Client._onRender = nil :: (() -> ())?

type Snapshot = { time: number, cf: CFrame }
type Track = {
	snaps: { Snapshot }, -- ascending by time
	player: Player?,
	character: Model?,
	root: BasePart?,
	rendered: CFrame?,
}

local TESTING = Config.TestingMode
local GHOST_FLAG = 0x8000 -- TESTING: Roblox-default position stream (blue box)
local INTERVAL = 1 / Config.SendRate
local MAX_SNAPS = 40

local localPlayer = Players.LocalPlayer
local started = false
local stream: UnreliableRemoteEvent

local tracks: { [number]: Track } = {}
local ghosts: { [number]: { Snapshot } } = {} -- TESTING only
local ghostRendered: { [number]: CFrame } = {}
local mode: "Plus" | "Default" = "Plus" -- TESTING can switch to "Default"
local idOf: { [Player]: number } = {}
local trackOf: { [Player]: Track } = {}

-- adaptive render delay (seconds behind server time)
local transitAvg: number? = nil
local jitterAvg = 0
local renderDelay = 0.1
local bytesIn = 0
local kbpsIn = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

---------------------------------------------------------------------------
-- id <-> player mapping (server sets the HitboxPlusId attribute)
---------------------------------------------------------------------------
local function getTrack(id: number): Track
	local t = tracks[id]
	if not t then
		t = { snaps = {} }
		tracks[id] = t
	end
	return t
end

local function bind(player: Player)
	local id = player:GetAttribute("HitboxPlusId")
	local old = idOf[player]
	if old and old ~= id then
		tracks[old] = nil
		idOf[player] = nil
		trackOf[player] = nil
	end
	if type(id) ~= "number" or player == localPlayer then
		return
	end
	local t = getTrack(id)
	t.player = player
	idOf[player] = id
	trackOf[player] = t
end

local function watchPlayer(player: Player)
	bind(player)
	player:GetAttributeChangedSignal("HitboxPlusId"):Connect(function()
		bind(player)
	end)
end

local function unwatchPlayer(player: Player)
	local id = idOf[player]
	if id then
		tracks[id] = nil
		ghosts[id] = nil
		ghostRendered[id] = nil
	end
	idOf[player] = nil
	trackOf[player] = nil
end

---------------------------------------------------------------------------
-- Receive
---------------------------------------------------------------------------
local function insertSnapshot(snaps: { Snapshot }, t: number, cf: CFrame)
	local n = #snaps
	if n > 0 then
		local last = snaps[n]
		if t <= last.time then
			return -- unreliable packets can arrive out of order: drop old ones
		end
		if (cf.Position - last.cf.Position).Magnitude > Config.TeleportSnapDistance then
			table.clear(snaps) -- teleport / respawn: snap, don't slide across the map
		elseif t - last.time > INTERVAL * 2.5 then
			-- resumed after idle: hold the old pose until just before the new one,
			-- otherwise the player would slowly glide over the whole idle gap
			table.insert(snaps, { time = t - INTERVAL, cf = last.cf })
		end
	end
	table.insert(snaps, { time = t, cf = cf })
	while #snaps > MAX_SNAPS do
		table.remove(snaps, 1)
	end
end

local function onEntity(id: number, t: number, cf: CFrame)
	if id >= GHOST_FLAG then
		if TESTING then
			local gid = id - GHOST_FLAG
			local g = ghosts[gid]
			if not g then
				g = {}
				ghosts[gid] = g
			end
			insertSnapshot(g, t, cf)
		end
		return
	end

	-- network stats drive the render delay
	local transit = now() - t
	if transitAvg == nil then
		transitAvg = transit
	else
		local avg = transitAvg :: number
		jitterAvg += (math.abs(transit - avg) - jitterAvg) * 0.05
		transitAvg = avg + (transit - avg) * 0.05
	end

	insertSnapshot(getTrack(id).snaps, t, cf)
end

local function onPacket(payload: unknown)
	if typeof(payload) == "buffer" then
		bytesIn += buffer.len(payload :: buffer) + 9
	end
	Codec.DecodeBroadcast(payload, onEntity)
end

---------------------------------------------------------------------------
-- Interpolation
---------------------------------------------------------------------------
local function evaluate(snaps: { Snapshot }, t: number): CFrame?
	local n = #snaps
	if n == 0 then
		return nil
	end
	local newestSnap = snaps[n]
	if t >= newestSnap.time then
		-- late packet: predict a little using the last velocity, then hold
		if n >= 2 then
			local prev = snaps[n - 1]
			local span = newestSnap.time - prev.time
			if span > 1e-4 and span <= INTERVAL * 4 then
				local ahead = math.min(t - newestSnap.time, Config.ExtrapolateLimit)
				local velocity = (newestSnap.cf.Position - prev.cf.Position) / span
				return newestSnap.cf + velocity * ahead
			end
		end
		return newestSnap.cf
	end
	if t <= snaps[1].time then
		return snaps[1].cf
	end
	for i = n - 1, 1, -1 do -- usually hits within 2-3 steps
		local a = snaps[i]
		if a.time <= t then
			local b = snaps[i + 1]
			return a.cf:Lerp(b.cf, (t - a.time) / (b.time - a.time))
		end
	end
	return snaps[1].cf
end

local function getRoot(track: Track): BasePart?
	local player = track.player
	local char = if player then player.Character else nil
	if not char then
		return nil
	end
	if track.character ~= char then
		if track.character then
			table.clear(track.snaps) -- respawned: old samples belong to the old body
		end
		track.character = char
		track.root = nil
	end
	local root = track.root
	if root and root.Parent == char then
		return root
	end
	local found = char:FindFirstChild("HumanoidRootPart") -- may be nil while streaming
	track.root = if found and found:IsA("BasePart") then found else nil
	return track.root
end

local function render(dt: number)
	-- target delay = average transit + jitter margin + half a tick, then ease towards it
	local target = (transitAvg or 0.1) + jitterAvg * 2.5 + INTERVAL * 0.5
	target = math.clamp(target, Config.MinInterpDelay, Config.MaxInterpDelay)
	renderDelay += (target - renderDelay) * math.min(1, dt * 2)

	local t = now() - renderDelay
	for _, track in tracks do
		local root = getRoot(track)
		local snaps = track.snaps
		if not root or #snaps == 0 or t - snaps[#snaps].time > Config.StaleAfter then
			track.rendered = nil
			continue -- no data for a while: let Roblox's replication drive it
		end
		local cf = evaluate(snaps, t)
		track.rendered = cf
		if cf and mode == "Plus" then
			root.CFrame = cf -- local only, never replicates; runs right before the frame renders
		end
		-- drop snapshots that can never be used again
		while #snaps > 2 and snaps[2].time < t - 0.5 do
			table.remove(snaps, 1)
		end
	end

	if TESTING then
		for gid, g in ghosts do
			local cf = if #g > 0 and t - g[#g].time <= Config.StaleAfter then evaluate(g, t) else nil
			ghostRendered[gid] = cf :: any
		end
		local hook = Client._onRender
		if hook then
			hook()
		end
	end
end

---------------------------------------------------------------------------
-- Upload (your own character)
---------------------------------------------------------------------------
local function myRoot(): BasePart?
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not hum or hum.Health <= 0 then
		return nil
	end
	return hum.RootPart
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Server time of what this client currently SEES for other players.
-- Send it with your attack remote; the server rewinds hitboxes to it.
function Client.GetViewTime(): number
	return now() - renderDelay
end

-- The CFrame this client is rendering for another player (nil if unknown).
function Client.GetCFrame(player: Player): CFrame?
	local track = trackOf[player]
	return if track then track.rendered else nil
end

-- TESTING: what the test tools need to draw hitboxes
export type DebugTarget = { player: Player, plus: CFrame?, roblox: CFrame? }
function Client._GetDebugTargets(): { DebugTarget }
	local out: { DebugTarget } = {}
	for id, track in tracks do
		local player = track.player
		if player then
			table.insert(out, { player = player, plus = track.rendered, roblox = ghostRendered[id] })
		end
	end
	return out
end

function Client.GetMode(): "Plus" | "Default"
	return mode
end

-- "Plus" = Hitbox Plus rendering, "Default" = untouched Roblox replication (TESTING only)
function Client._SetMode(newMode: "Plus" | "Default")
	if TESTING then
		mode = newMode
	end
end

function Client.GetStats(): { delayMs: number, jitterMs: number, kbpsIn: number, tracked: number }
	local count = 0
	for _ in tracks do
		count += 1
	end
	return {
		delayMs = math.round(renderDelay * 1000),
		jitterMs = math.round(jitterAvg * 1000),
		kbpsIn = math.round(kbpsIn * 10) / 10,
		tracked = count,
	}
end

function Client.Start()
	if started then
		return
	end
	started = true
	local t0 = os.clock()

	local folder = ReplicatedStorage:WaitForChild("HitboxPlusRemotes", 30)
	local remote = if folder then folder:WaitForChild("Stream", 30) else nil
	if not remote or not remote:IsA("UnreliableRemoteEvent") then
		Logger.Warn("Stream remote not found. Is the HitboxPlus server script running?")
		return
	end
	stream = remote

	stream.OnClientEvent:Connect(onPacket)
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(unwatchPlayer)
	for _, p in Players:GetPlayers() do
		watchPlayer(p)
	end

	RunService.PreRender:Connect(render)

	local acc = 0
	local statsClock = 0
	RunService.PostSimulation:Connect(function(dt: number)
		statsClock += dt
		if statsClock >= 1 then
			kbpsIn = bytesIn / 1000 / statsClock
			bytesIn, statsClock = 0, 0
		end

		acc += dt
		if acc < INTERVAL then
			return
		end
		acc = math.min(acc - INTERVAL, INTERVAL)
		local root = myRoot()
		if root then
			stream:FireServer(Codec.EncodeUpload(now(), root.CFrame))
		end
	end)

	if TESTING then
		task.spawn(function()
			require(script.Parent.TestTools).StartClient(Client)
		end)
	end

	Logger.Banner("Client", (os.clock() - t0) * 1000, {
		`Smooth {Config.SendRate} Hz players (adaptive interpolation)`,
		"Press F9 to see this log in a live game",
		if TESTING
			then `TESTING: {Config.TestModeKey.Name} = Roblox default / Hitbox Plus, {Config.TestHitboxKey.Name} = show hitboxes`
			else "Release build",
	})
end

return Client
