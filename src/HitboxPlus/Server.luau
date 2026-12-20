--!strict
-- Hitbox Plus server: receives 60 Hz positions, validates them, relays them to
-- other clients inside a bandwidth budget, and keeps a short position history
-- for lag-compensated hitboxes.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Codec = require(script.Parent.Codec)
local Config = require(script.Parent.Config)
local Geometry = require(script.Parent.Geometry)
local Logger = require(script.Parent.Logger)

local Server = {}

-- TESTING hook, set by TestTools: called after every hitbox query
Server._onQuery = nil :: ((QueryInfo) -> ())?

type Sample = { time: number, cf: CFrame }
type Entity = {
	player: Player,
	id: number,
	history: { Sample }, -- ring buffer
	head: number, -- index of newest sample
	count: number,
	version: number, -- bumps on every new sample
	sigVersion: number, -- last version that moved noticeably
	sigCF: CFrame?,
	offset: number?, -- smoothed (server receive time - client send time)
	lastClientTime: number,
	lastRecv: number,
	packets: number, -- rate limit counter
	windowStart: number,
	rejects: number,
	root: BasePart?,
	charConn: RBXScriptConnection?,
	rbxCF: CFrame?, -- TESTING: Roblox's own replicated root this tick
}
type Recipient = { sent: { [number]: number }, sentAt: { [number]: number } }

export type TargetResult = { player: Player, cf: CFrame, size: Vector3, hit: boolean }
export type QueryInfo = {
	attacker: Player?,
	kind: "box" | "ball",
	cf: CFrame,
	size: Vector3,
	mode: "Plus" | "Default",
	rewindMs: number,
	targets: { TargetResult },
}

export type QueryOptions = {
	ViewTime: number?, -- from HitboxPlus.Client.GetViewTime() on the attacker's client
	Exclude: { Player }?,
	IncludeNPCs: boolean?, -- also return non-player Humanoid models (server-owned, no rewind)
}

local TESTING = Config.TestingMode
local GHOST_FLAG = 0x8000 -- TESTING: id + flag = Roblox-default position of that player
local INTERVAL = 1 / Config.SendRate
local RING = math.ceil(Config.SendRate * Config.HistoryLength * 1.5) + 8
local MAX_PACKETS_PER_SEC = Config.SendRate * 2 + 10
-- per-tick byte budget per client, minus header + remote overhead (~9 B)
local ENTITIES_PER_TICK =
	math.max(4, math.floor((Config.MaxKBpsPerClient * 1000 / Config.SendRate - Codec.HEADER_SIZE - 9) / Codec.ENTITY_SIZE))

local started = false
local stream: UnreliableRemoteEvent
local entities: { [Player]: Entity } = {}
local recipients: { [Player]: Recipient } = {}
local freeIds: { number } = {}
local nextId = 1
local tickCount = 0

local function serverTime(): number
	return workspace:GetServerTimeNow()
end

---------------------------------------------------------------------------
-- History (ring buffer)
---------------------------------------------------------------------------
local function push(e: Entity, t: number, cf: CFrame)
	e.head = e.head % RING + 1
	local slot = e.history[e.head]
	if slot then
		slot.time, slot.cf = t, cf -- reuse table, no garbage
	else
		e.history[e.head] = { time = t, cf = cf }
	end
	e.count = math.min(e.count + 1, RING)
	e.version += 1

	local sig = e.sigCF
	if not sig or (sig.Position - cf.Position).Magnitude > Config.MoveThreshold or sig.LookVector:Dot(cf.LookVector) < 0.99995 then
		e.sigCF = cf
		e.sigVersion = e.version
	end
end

local function newest(e: Entity): Sample?
	return if e.count > 0 then e.history[e.head] else nil
end

local function clearHistory(e: Entity)
	e.count, e.head = 0, 0
	e.sigCF = nil
	e.offset = nil
	e.lastClientTime = -math.huge
	e.root = nil
end

local function sampleAt(e: Entity, t: number): CFrame?
	if e.count == 0 then
		return nil
	end
	local idx = e.head
	local newer: Sample? = nil
	for _ = 1, e.count do -- newest -> oldest
		local s = e.history[idx]
		if s.time <= t then
			if not newer then
				return s.cf -- t is newer than all history
			end
			local span = newer.time - s.time
			local alpha = if span > 1e-6 then (t - s.time) / span else 1
			return s.cf:Lerp(newer.cf, alpha)
		end
		newer = s
		idx = (idx - 2) % RING + 1
	end
	return if newer then newer.cf else nil -- t older than history: oldest sample
end

---------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------
local function getRoot(e: Entity): BasePart?
	local char = e.player.Character
	if not char then
		return nil
	end
	local root = e.root
	if root and root.Parent == char then
		return root
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local found = if hum and hum.RootPart then hum.RootPart else char:FindFirstChild("HumanoidRootPart")
	e.root = if found and found:IsA("BasePart") then found else nil
	return e.root
end

local function onPlayerAdded(player: Player)
	if entities[player] then
		return
	end
	local id = table.remove(freeIds)
	if not id then
		id = nextId
		nextId += 1
	end
	local e: Entity = {
		player = player,
		id = id,
		history = table.create(RING),
		head = 0,
		count = 0,
		version = 0,
		sigVersion = 0,
		lastClientTime = -math.huge,
		lastRecv = 0,
		packets = 0,
		windowStart = 0,
		rejects = 0,
	}
	e.charConn = player.CharacterAdded:Connect(function()
		clearHistory(e)
	end)
	entities[player] = e
	recipients[player] = { sent = {}, sentAt = {} }
	player:SetAttribute("HitboxPlusId", id)
	Logger.Debug("%s joined (id %d)", player.Name, id)
end

local function onPlayerRemoving(player: Player)
	local e = entities[player]
	if e then
		if e.charConn then
			e.charConn:Disconnect()
		end
		for _, r in recipients do
			r.sent[e.id] = nil
			r.sentAt[e.id] = nil
		end
		-- reuse the id later; clients map ids through the HitboxPlusId attribute
		local freedId = e.id
		task.delay(5, function()
			table.insert(freeIds, freedId)
		end)
	end
	entities[player] = nil
	recipients[player] = nil
end

---------------------------------------------------------------------------
-- Receive (client -> server)
---------------------------------------------------------------------------
local function pushServerPosition(e: Entity, root: BasePart, now: number)
	local last = newest(e)
	if not last or now - last.time >= INTERVAL * 0.9 then
		push(e, if last then math.max(now, last.time + 1e-4) else now, root.CFrame)
	end
end

local function onUpload(player: Player, payload: unknown)
	local e = entities[player]
	if not e then
		return
	end
	local now = serverTime()

	-- rate limit (packet spam)
	if now - e.windowStart >= 1 then
		e.windowStart, e.packets = now, 0
	end
	e.packets += 1
	if e.packets > MAX_PACKETS_PER_SEC then
		return
	end

	local t, cf = Codec.DecodeUpload(payload)
	if not t or not cf then
		return
	end
	-- timestamps must move forward and be close to real time
	if t <= e.lastClientTime or t > now + 1 or t < now - 2 then
		return
	end

	local root = getRoot(e)
	if not root then
		return
	end

	-- anti-teleport: the custom stream may not drift far from Roblox's own replication
	local drift = (cf.Position - root.Position).Magnitude
	if drift > Config.MaxDesync + root.AssemblyLinearVelocity.Magnitude * 0.5 then
		e.rejects += 1
		if e.rejects % 60 == 1 then
			Logger.Debug("%s: rejected packet (drift %.1f studs)", player.Name, drift)
		end
		pushServerPosition(e, root, now) -- others see the real position, never the fake one
		return
	end

	-- map the client clock onto the server receive timeline: keeps the client's
	-- even 60 Hz spacing (no network jitter) but on a timeline the server owns
	local off = now - t
	local smoothed = if e.offset then e.offset + (off - e.offset) * 0.1 else off
	e.offset = smoothed
	local stamped = math.min(t + smoothed, now)
	local last = newest(e)
	if last and stamped <= last.time then
		stamped = last.time + 1e-4
	end

	e.lastClientTime = t
	e.lastRecv = now
	push(e, stamped, cf)
end

---------------------------------------------------------------------------
-- Broadcast (server -> clients), runs at SendRate
---------------------------------------------------------------------------
type Candidate = Codec.Entry

local pool: { Candidate } = {}
local list: { Candidate } = {}

local function byPriority(a: Candidate, b: Candidate): boolean
	return a.priority > b.priority
end

local function broadcast(now: number)
	tickCount += 1

	-- fallback: no packets lately (lag spike, dead client, exploit) -> Roblox's position
	for _, e in entities do
		local root = getRoot(e)
		if root and now - e.lastRecv > Config.FallbackAfter then
			pushServerPosition(e, root, now)
		end
		if TESTING then
			e.rbxCF = if root then root.CFrame else nil
		end
	end

	for player, r in recipients do
		local me = entities[player]
		local mine = if me then newest(me) else nil
		local myPos = if mine then mine.cf.Position else nil
		table.clear(list)
		local n = 0

		for _, e in entities do
			if e == me then
				continue
			end
			local s = newest(e)
			if not s then
				continue
			end
			local sent = r.sent[e.id] or 0
			if e.version <= sent then
				continue
			end
			local age = now - (r.sentAt[e.id] or 0)
			if sent >= e.sigVersion and age < Config.KeepAlive then
				continue -- idle and the client already has the latest movement
			end
			local dist = if myPos then (s.cf.Position - myPos).Magnitude else 0
			local divisor = if dist <= Config.NearDistance then 1 elseif dist <= Config.FarDistance then 2 else 4
			if divisor > 1 and (tickCount + e.id) % divisor ~= 0 and age < Config.KeepAlive then
				continue
			end

			n += 1
			local c = pool[n]
			if not c then
				c = { id = 0, time = 0, cf = CFrame.identity, priority = 0, version = 0 }
				pool[n] = c
			end
			c.id, c.time, c.cf, c.version = e.id, s.time, s.cf, e.version
			c.priority = age / (1 + dist / Config.NearDistance) -- close + stale first
			list[n] = c
		end

		if n > ENTITIES_PER_TICK then
			table.sort(list, byPriority)
			n = ENTITIES_PER_TICK -- the rest wait for the next tick (they keep priority)
		end

		for i = 1, n do
			local c = list[i]
			r.sent[c.id] = c.version
			r.sentAt[c.id] = now
		end

		-- TESTING: testers with hitboxes on also get Roblox's own position (blue box)
		if TESTING and player:GetAttribute("HitboxPlusView") == true then
			for _, e in entities do
				local rbx = e.rbxCF
				if e == me or not rbx then
					continue
				end
				n += 1
				local c = pool[n]
				if not c then
					c = { id = 0, time = 0, cf = CFrame.identity, priority = 0, version = 0 }
					pool[n] = c
				end
				c.id, c.time, c.cf = e.id + GHOST_FLAG, now, rbx
				list[n] = c
			end
		end

		local i = 1
		while i <= n do
			local j = math.min(i + Codec.MAX_PER_PACKET - 1, n)
			stream:FireClient(player, Codec.EncodeBroadcast(now, list, i, j))
			i = j + 1
		end
	end
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Where was this player at server time t? Interpolated from 60 Hz history.
function Server.GetCFrameAt(player: Player, t: number): CFrame?
	local e = entities[player]
	return if e then sampleAt(e, t) else nil
end

-- Latest known CFrame (fresher than Roblox's replicated position).
function Server.GetCFrame(player: Player): CFrame?
	local e = entities[player]
	if TESTING and e and player:GetAttribute("HitboxPlusMode") == "Default" then
		local root = getRoot(e) -- TESTING: old Roblox behaviour
		return if root then root.CFrame else nil
	end
	local s = if e then newest(e) else nil
	return if s then s.cf else nil
end

-- Clamp a client-reported view time into the allowed rewind window.
function Server.ResolveTime(attacker: Player?, viewTime: unknown): number
	local now = serverTime()
	local t: number
	if type(viewTime) == "number" and viewTime == viewTime then
		t = viewTime
	else
		local ping = if attacker then attacker:GetNetworkPing() else 0
		t = now - ping - INTERVAL * 2 -- estimate when no view time was sent
	end
	return math.clamp(t, now - Config.MaxRewind, now)
end

local function debugDraw(cf: CFrame, size: Vector3, ball: boolean, color: Color3)
	local p = Instance.new("Part")
	p.Name = "HitboxPlusDebug"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 0.6
	p.Color = color
	p.Material = Enum.Material.ForceField
	if ball then
		p.Shape = Enum.PartType.Ball
	end
	p.Size = size
	p.CFrame = cf
	p.Parent = workspace
	task.delay(0.3, p.Destroy, p)
end

local HIT_COLOR = Color3.fromRGB(255, 70, 70)
local MISS_COLOR = Color3.fromRGB(80, 220, 120)
local QUERY_COLOR = Color3.fromRGB(0, 170, 255)

local function query(
	attacker: Player?,
	shape: QueryInfo,
	test: (CFrame, Vector3) -> boolean,
	opts: QueryOptions?,
	npcParts: () -> { BasePart }
): ({ Player }, { Model })
	local o: QueryOptions = opts or {}
	local t = Server.ResolveTime(attacker, o.ViewTime)
	-- TESTING: an attacker in "Default" mode gets old Roblox behaviour (no rewind, Roblox positions)
	local useDefault = TESTING and attacker ~= nil and attacker:GetAttribute("HitboxPlusMode") == "Default"
	local results: { TargetResult }? = if TESTING then {} else nil
	local excluded: { [Player]: boolean } = {}
	if attacker then
		excluded[attacker] = true
	end
	if o.Exclude then
		for _, p in o.Exclude do
			excluded[p] = true
		end
	end

	local hitPlayers: { Player } = {}
	for player, e in entities do
		if excluded[player] then
			continue
		end
		local char = player.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if not hum or hum.Health <= 0 then
			continue
		end
		local cf: CFrame?
		if useDefault then
			local root = getRoot(e)
			cf = if root then root.CFrame else nil
		else
			cf = sampleAt(e, t)
		end
		if not cf then
			continue
		end
		local boxCF = cf * Config.CharacterHitboxOffset
		local hit = test(boxCF, Config.CharacterHitboxSize)
		if results then
			table.insert(results, { player = player, cf = boxCF, size = Config.CharacterHitboxSize, hit = hit })
		end
		if Config.DebugHitboxes then
			debugDraw(boxCF, Config.CharacterHitboxSize, false, if hit then HIT_COLOR else MISS_COLOR)
		end
		if hit then
			table.insert(hitPlayers, player)
		end
	end

	local hitNpcs: { Model } = {}
	if o.IncludeNPCs then
		local seen: { [Model]: boolean } = {}
		for _, part in npcParts() do
			local model = part:FindFirstAncestorOfClass("Model")
			if model and not seen[model] and not Players:GetPlayerFromCharacter(model) then
				seen[model] = true
				local hum = model:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					table.insert(hitNpcs, model)
				end
			end
		end
	end
	local hook = Server._onQuery
	if results and hook then
		shape.attacker = attacker
		shape.mode = if useDefault then "Default" else "Plus"
		shape.rewindMs = if useDefault then 0 else math.round((serverTime() - t) * 1000)
		shape.targets = results
		task.spawn(hook, shape)
	end
	return hitPlayers, hitNpcs
end

-- Lag-compensated box hitbox. Returns (players hit, NPC models hit).
function Server.QueryBox(attacker: Player?, cframe: CFrame, size: Vector3, opts: QueryOptions?): ({ Player }, { Model })
	if Config.DebugHitboxes then
		debugDraw(cframe, size, false, QUERY_COLOR)
	end
	local shape: QueryInfo = { kind = "box", cf = cframe, size = size, mode = "Plus", rewindMs = 0, targets = {} }
	return query(attacker, shape, function(cf: CFrame, sz: Vector3): boolean
		return Geometry.BoxBox(cframe, size, cf, sz)
	end, opts, function(): { BasePart }
		return workspace:GetPartBoundsInBox(cframe, size)
	end)
end

-- Lag-compensated sphere hitbox. Returns (players hit, NPC models hit).
function Server.QueryRadius(attacker: Player?, position: Vector3, radius: number, opts: QueryOptions?): ({ Player }, { Model })
	if Config.DebugHitboxes then
		debugDraw(CFrame.new(position), Vector3.one * radius * 2, true, QUERY_COLOR)
	end
	local shape: QueryInfo =
		{ kind = "ball", cf = CFrame.new(position), size = Vector3.one * radius * 2, mode = "Plus", rewindMs = 0, targets = {} }
	return query(attacker, shape, function(cf: CFrame, sz: Vector3): boolean
		return Geometry.SphereBox(position, radius, cf, sz)
	end, opts, function(): { BasePart }
		return workspace:GetPartBoundsInRadius(position, radius)
	end)
end

-- Was `player` within `maxDistance` of `position` at their view time?
-- Use it so exploiters can't send hitboxes from across the map.
function Server.IsNear(player: Player, position: Vector3, maxDistance: number, viewTime: unknown): boolean
	local cf = Server.GetCFrameAt(player, Server.ResolveTime(player, viewTime)) or Server.GetCFrame(player)
	return cf ~= nil and (cf.Position - position).Magnitude <= maxDistance
end

function Server.Start()
	if started then
		return
	end
	started = true
	local t0 = os.clock()

	local existing = ReplicatedStorage:FindFirstChild("HitboxPlusRemotes")
	local folder = if existing and existing:IsA("Folder") then existing else Instance.new("Folder")
	folder.Name = "HitboxPlusRemotes"
	local found = folder:FindFirstChild("Stream")
	stream = if found and found:IsA("UnreliableRemoteEvent") then found else Instance.new("UnreliableRemoteEvent")
	stream.Name = "Stream"
	stream.Parent = folder
	folder.Parent = ReplicatedStorage

	stream.OnServerEvent:Connect(onUpload)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < INTERVAL then
			return
		end
		acc = math.min(acc - INTERVAL, INTERVAL) -- never spiral after a hitch
		broadcast(serverTime())
	end)

	if TESTING then
		require(script.Parent.TestTools).StartServer(Server)
	end
	task.spawn(require(script.Parent.Updater).Check)

	Logger.Banner("Server", (os.clock() - t0) * 1000, {
		`{Config.SendRate} Hz replication (Roblox default ≈ 20 Hz)`,
		`Lag compensation up to {math.round(Config.MaxRewind * 1000)} ms`,
		`Bandwidth cap {Config.MaxKBpsPerClient} KB/s per player`,
		"Anti-teleport + packet rate limit ON",
	})
	if TESTING then
		Logger.Warn("TESTING MODE is ON (test panel, H/J keys). Set Config.TestingMode = false before release!")
	end
end

return Server
