# Hitbox Plus

**60 Hz player replication + lag-compensated server hitboxes for Roblox.**
By **ELITE GAME$** · Apache-2.0

**[Get it on the Creator Store](https://create.roblox.com/store/asset/93711385938812)**

Roblox's default character replication feels like ~20 Hz, so other players look
behind where they really are and melee/sword hitboxes miss. Hitbox Plus streams
every character at 60 Hz in compact binary packets, renders them with adaptive
interpolation, and lets the server check hits at the moment the attacker saw them.

## Features

- **60 Hz replication** — 22 bytes per player per update, batched into one packet per tick
- **No lag spikes** — per-client bandwidth cap (default 22 KB/s), distance tiers (60 / 30 / 15 Hz), idle players are not re-sent
- **Smooth movement** — adaptive interpolation delay that follows each client's ping and jitter, short extrapolation for late packets, teleports snap instead of sliding
- **Lag compensation** — 1 s position history on the server; `QueryBox` / `QueryRadius` rewind targets to the attacker's view time (max 300 ms)
- **Exploit-safe** — strict buffer validation, NaN/inf rejection, packet rate limit, anti-teleport (the custom stream can't drift from Roblox's own position)
- **Clean console output** — load banner with stats, update notice from `version.json`
- **Test tools** (testing builds only) — switch to Roblox default with **H**, show hitboxes with **J**, live stats panel

## Install

### Creator Store model (easiest)

1. Get **[Hitbox Plus](https://create.roblox.com/store/asset/93711385938812)** from the Creator Store (or download `HitboxPlus-Model.rbxmx` from
   [Releases](https://github.com/gegeenzaya893-cmd/hitboxplus/releases/latest) and *Insert from File*).
2. Leave it in **Workspace** and press **Play**. It sets itself up.

Inside the model, `Loader` has two switches:

| Setting | Default | |
|---|---|---|
| `AUTO_SETUP` | `true` | `false` = place the parts yourself (steps are in the Loader) |
| `INSTALL_EXAMPLE` | `false` | `true` = also adds the Punch test tool |

### Manual install (Command Bar)

1. Download `HitboxPlus-Install.rbxmx` from [Releases](https://github.com/gegeenzaya893-cmd/hitboxplus/releases/latest).
2. In Studio: right-click **Workspace → Insert from File**.
3. Paste in the **Command Bar** to put everything in place:

```lua
local f=workspace.HitboxPlus_Install local function m(n,p) local o=f:FindFirstChild(n,true) if o then o.Parent=p end end m("HitboxPlus",game.ReplicatedStorage) m("HitboxPlusServer",game.ServerScriptService) m("HitboxPlusClient",game.StarterPlayer.StarterPlayerScripts) m("PunchServer",game.ServerScriptService) m("Punch",game.StarterPack) f:Destroy()
```

| Instance | Type | Goes in |
|---|---|---|
| `HitboxPlus` | ModuleScript | ReplicatedStorage |
| `HitboxPlusServer` | Script | ServerScriptService |
| `HitboxPlusClient` | LocalScript | StarterPlayer › StarterPlayerScripts |
| `PunchServer` *(example)* | Script | ServerScriptService |
| `Punch` *(example)* | Tool | StarterPack |

Want to try it first? Open `HitboxPlus-TestPlace.rbxlx` and press **Test → Start Server, 2 Players**.

### Wally

```toml
HitboxPlus = "gegeenzaya893-cmd/hitboxplus@1.0.0"
```

### Rojo

`default.project.json` builds the module, `install.project.json` the install folder,
`testplace.project.json` a full test place.

## Usage

```lua
-- Server (Script)
local HitboxPlus = require(game.ReplicatedStorage.HitboxPlus)
HitboxPlus.Server.Start()

-- Client (LocalScript)
local HitboxPlus = require(game.ReplicatedStorage.HitboxPlus)
HitboxPlus.Client.Start()
```

### A lag-compensated attack

```lua
-- client: send WHEN you saw the other players
attackRemote:FireServer(HitboxPlus.Client.GetViewTime())

-- server
attackRemote.OnServerEvent:Connect(function(player, viewTime)
	if type(viewTime) ~= "number" then return end
	-- (your cooldown check here)
	local origin = HitboxPlus.Server.GetCFrame(player)
	if not origin then return end
	local players, npcs = HitboxPlus.Server.QueryBox(player, origin * CFrame.new(0, 0, -3.5), Vector3.new(5, 5, 5), {
		ViewTime = viewTime,
		IncludeNPCs = true,
	})
	for _, target in players do
		local hum = target.Character and target.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum:TakeDamage(10)
		end
	end
end)
```

See `example/` for a complete punch tool with cooldowns.

## API

### Server

| Function | Returns | |
|---|---|---|
| `Start()` | | Starts replication (call once) |
| `QueryBox(attacker, cframe, size, opts?)` | `{Player}, {Model}` | Lag-compensated box hitbox |
| `QueryRadius(attacker, position, radius, opts?)` | `{Player}, {Model}` | Lag-compensated sphere hitbox |
| `GetCFrame(player)` | `CFrame?` | Latest 60 Hz position |
| `GetCFrameAt(player, serverTime)` | `CFrame?` | Position at a past server time |
| `IsNear(player, position, maxDistance, viewTime?)` | `boolean` | Reach check against exploiters |
| `ResolveTime(attacker, viewTime)` | `number` | Clamped rewind time |

`opts`: `ViewTime: number?`, `Exclude: {Player}?`, `IncludeNPCs: boolean?`

### Client

| Function | Returns | |
|---|---|---|
| `Start()` | | Starts upload + rendering (call once) |
| `GetViewTime()` | `number` | Server time of what you currently see — send it with attacks |
| `GetCFrame(player)` | `CFrame?` | Where another player is rendered |
| `GetStats()` | `{ delayMs, jitterMs, kbpsIn, tracked }` | Network stats |

## Configuration

Everything is in `HitboxPlus › Config`. The important ones:

| Key | Default | |
|---|---|---|
| `SendRate` | `60` | Updates per second |
| `MaxKBpsPerClient` | `22` | Download cap per player |
| `MaxRewind` | `0.3` | Max lag compensation (seconds) |
| `CharacterHitboxSize` | `4, 5.5, 2.5` | Player hitbox |
| `TestingMode` | `false` | `true` = test panel, H/J keys (testing only) |
| `CheckForUpdates` | `true` | Needs *Allow HTTP Requests* |

## Testing build

With `TestingMode = true`:

- **H** — switch between Hitbox Plus and Roblox default (client view *and* server hit checks)
- **J** — show hitboxes: red = Hitbox Plus, blue = Roblox default, yellow = attack checked by the server, green/gray = hit/miss
- Stats panel (top left) and an attack log in the Output

Release: set `TestingMode = false` (or delete the `TestTools` module).

## Монгол

Hitbox Plus нь тоглогчдыг 60 Hz-ээр харуулж, серверийн хитбоксыг lag compensation-тэй
шалгадаг сан. Суулгах: Releases-ээс `HitboxPlus.rbxm` татаж, дээрх Command Bar мөрийг
ажиллуул. Тест: **H** = Roblox default руу шилжих, **J** = хитбокс харах.
Release хийхдээ `Config.TestingMode = false`.

## License

Apache-2.0 — free to use and modify. Keep the `NOTICE` file and credit
**Hitbox Plus by ELITE GAME$** when you redistribute it.
