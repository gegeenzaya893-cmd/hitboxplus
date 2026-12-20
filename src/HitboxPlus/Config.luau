--!strict
-- Hitbox Plus configuration. Edit values here; server and client both read this.
return table.freeze({
	Version = "1.0.0",
	Credit = "ELITE GAME$",

	-- Replication -----------------------------------------------------------
	SendRate = 60, -- Hz. Client upload + server broadcast tick (Roblox default feels ~20 Hz)
	NearDistance = 80, -- studs. Players closer than this get every tick (combat range)
	FarDistance = 250, -- studs. Beyond this: every 4th tick. Between: every 2nd tick
	MaxKBpsPerClient = 22, -- KB/s download cap per client. Closest / stalest players win
	KeepAlive = 1, -- seconds. Idle players are re-sent at least this often
	MoveThreshold = 0.02, -- studs. Smaller movement counts as "idle" (not re-sent)
	TeleportSnapDistance = 25, -- studs. Bigger jumps snap instead of sliding

	-- Client interpolation --------------------------------------------------
	MinInterpDelay = 0.035, -- seconds. Lower bound for the adaptive render delay
	MaxInterpDelay = 0.3, -- seconds. Upper bound
	ExtrapolateLimit = 0.08, -- seconds of prediction when a packet is late
	StaleAfter = 2.5, -- seconds without data -> hand the character back to Roblox

	-- Server / lag compensation ---------------------------------------------
	HistoryLength = 1, -- seconds of position history kept per player
	MaxRewind = 0.3, -- seconds. Max lag compensation (anti "hit the past" abuse)
	MaxDesync = 10, -- studs the custom position may differ from Roblox's own (+ speed allowance)
	FallbackAfter = 0.25, -- seconds without packets -> server streams Roblox's position instead

	-- Character hitbox used by the query functions --------------------------
	CharacterHitboxSize = Vector3.new(4, 5.5, 2.5),
	CharacterHitboxOffset = CFrame.new(0, -0.25, 0), -- relative to HumanoidRootPart

	-- TESTING BUILD ONLY ------------------------------------------------------
	-- true  = test panel, H/J keys, visible hitboxes, switch to Roblox default
	-- false = RELEASE: all test tools are gone (no panel, no keys, no extra traffic)
	TestingMode = false,
	TestModeKey = Enum.KeyCode.H, -- Hitbox Plus <-> Roblox default
	TestHitboxKey = Enum.KeyCode.J, -- show / hide hitboxes

	-- Console / debug ---------------------------------------------------------
	CheckForUpdates = true, -- server checks GitHub version.json once on start
	Logs = true, -- load banner + important messages
	Verbose = false, -- extra logs (joins, rejected packets)
	DebugHitboxes = false, -- draw every hitbox query in workspace for 0.3 s
})
