--!strict
--[[
	Hitbox Plus — TEST BUILD TOOLS
	Loaded only when Config.TestingMode = true. For release: set it to false
	(you can also delete this ModuleScript entirely).

	Client:  test panel, H = Hitbox Plus <-> Roblox default, J = show hitboxes
	Visuals: red   = where Hitbox Plus shows the player (60 Hz)
	         blue  = where Roblox's default replication has the player (server)
	         yellow = the attack hitbox the server checked
	         green / gray = target boxes the server checked (hit / miss)
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(script.Parent.Config)
local Logger = require(script.Parent.Logger)

local TestTools = {}

type Mode = "Plus" | "Default"

local COLORS = table.freeze({
	Bg = Color3.fromRGB(20, 22, 27),
	Surface = Color3.fromRGB(32, 35, 43),
	SurfaceHover = Color3.fromRGB(42, 46, 56),
	Stroke = Color3.fromRGB(58, 63, 76),
	Text = Color3.fromRGB(232, 234, 240),
	Muted = Color3.fromRGB(148, 154, 168),
	Plus = Color3.fromRGB(235, 64, 72),
	Roblox = Color3.fromRGB(64, 140, 255),
	Query = Color3.fromRGB(255, 196, 64),
	Hit = Color3.fromRGB(80, 214, 120),
	Miss = Color3.fromRGB(150, 150, 160),
})

local FONT_UI = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)
local FONT_BOLD = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local FONT_MONO = Font.new("rbxasset://fonts/families/RobotoMono.json")

local MODE_NAME: { [Mode]: string } = { Plus = "Hitbox Plus", Default = "Roblox default" }
local FLASH_TIME = 0.7

---------------------------------------------------------------------------
-- SERVER
---------------------------------------------------------------------------
function TestTools.StartServer(Server: any)
	local folder = ReplicatedStorage:WaitForChild("HitboxPlusRemotes") :: Folder
	local remote = Instance.new("RemoteEvent")
	remote.Name = "Debug"
	remote.Parent = folder

	local lastMsg: { [Player]: number } = {}

	remote.OnServerEvent:Connect(function(player: Player, kind: unknown, value: unknown)
		local now = os.clock()
		if now - (lastMsg[player] or 0) < 0.1 then
			return -- rate limit
		end
		lastMsg[player] = now
		if kind == "mode" and (value == "Plus" or value == "Default") then
			player:SetAttribute("HitboxPlusMode", value)
			Logger.Info("%s switched to %s", player.Name, MODE_NAME[value :: Mode])
		elseif kind == "view" and type(value) == "boolean" then
			player:SetAttribute("HitboxPlusView", value)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastMsg[player] = nil
	end)

	Server._onQuery = function(info: any)
		local targets = {}
		local names = {}
		for _, t in info.targets do
			table.insert(targets, { cf = t.cf, size = t.size, hit = t.hit })
			if t.hit then
				table.insert(names, t.player.Name)
			end
		end
		local attackerName = if info.attacker then info.attacker.Name else "server"
		Logger.Info(
			"%s attack | %s | rewind %d ms | hit: %s",
			attackerName,
			MODE_NAME[info.mode :: Mode],
			info.rewindMs,
			if #names > 0 then table.concat(names, ", ") else "nobody"
		)

		local payload = { kind = info.kind, cf = info.cf, size = info.size, targets = targets }
		for _, p in Players:GetPlayers() do
			if p:GetAttribute("HitboxPlusView") == true then
				remote:FireClient(p, "query", payload)
			end
		end
	end
end

---------------------------------------------------------------------------
-- CLIENT: visuals
---------------------------------------------------------------------------
local visuals: Folder

local function makeBox(color: Color3, transparency: number): BoxHandleAdornment
	local box = Instance.new("BoxHandleAdornment")
	box.Name = "HitboxPlusBox"
	box.Adornee = workspace.Terrain -- terrain sits at the origin, so CFrame is world space
	box.Color3 = color
	box.Transparency = transparency
	box.AlwaysOnTop = false
	box.ZIndex = 1
	box.Visible = false
	box.Parent = visuals
	return box
end

local function flash(kind: string, cf: CFrame, size: Vector3, color: Color3)
	local adorn: HandleAdornment
	if kind == "ball" then
		local ball = Instance.new("SphereHandleAdornment")
		ball.Radius = size.X * 0.5
		adorn = ball
	else
		local box = Instance.new("BoxHandleAdornment")
		box.Size = size
		adorn = box
	end
	adorn.Name = "HitboxPlusFlash"
	adorn.Adornee = workspace.Terrain
	adorn.CFrame = cf
	adorn.Color3 = color
	adorn.Transparency = 0.45
	adorn.AlwaysOnTop = true
	adorn.ZIndex = 2
	adorn.Parent = visuals
	TweenService:Create(adorn, TweenInfo.new(FLASH_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Transparency = 1,
	}):Play()
	task.delay(FLASH_TIME, adorn.Destroy, adorn)
end

---------------------------------------------------------------------------
-- CLIENT: panel UI (test build, kept small and out of the way)
---------------------------------------------------------------------------
local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function label(parent: Instance, text: string, font: Font, size: number, color: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.FontFace = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Text = text
	l.Size = UDim2.new(1, 0, 0, size + 6)
	l.Parent = parent
	return l
end

local function button(parent: Instance, order: number, keyName: string, onClick: () -> ()): TextLabel
	local b = Instance.new("TextButton")
	b.AutoButtonColor = false
	b.Text = ""
	b.BorderSizePixel = 0
	b.BackgroundColor3 = COLORS.Surface
	b.Size = UDim2.new(1, 0, 0, 44) -- thumb-sized
	b.LayoutOrder = order
	corner(b, 6)
	stroke(b, COLORS.Stroke)

	local scale = Instance.new("UIScale")
	scale.Parent = b

	local text = label(b, "", FONT_UI, 13, COLORS.Text)
	text.RichText = true
	text.Position = UDim2.fromOffset(12, 0)
	text.Size = UDim2.new(1, -60, 1, 0)

	local key = label(b, keyName, FONT_MONO, 12, COLORS.Muted)
	key.TextXAlignment = Enum.TextXAlignment.Center
	key.BackgroundTransparency = 0
	key.BackgroundColor3 = COLORS.Bg
	key.AnchorPoint = Vector2.new(1, 0.5)
	key.Position = UDim2.new(1, -10, 0.5, 0)
	key.Size = UDim2.fromOffset(30, 24)
	corner(key, 4)

	local quick = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	b.MouseEnter:Connect(function()
		TweenService:Create(b, quick, { BackgroundColor3 = COLORS.SurfaceHover }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(b, quick, { BackgroundColor3 = COLORS.Surface }):Play()
		TweenService:Create(scale, quick, { Scale = 1 }):Play()
	end)
	b.MouseButton1Down:Connect(function()
		TweenService:Create(scale, quick, { Scale = 0.97 }):Play()
	end)
	b.MouseButton1Up:Connect(function()
		TweenService:Create(scale, quick, { Scale = 1 }):Play()
	end)
	b.Activated:Connect(onClick)
	b.Parent = parent
	return text
end

local function legendRow(parent: Instance, color: Color3, text: string)
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Size = UDim2.new(1, 0, 0, 16)
	local swatch = Instance.new("Frame")
	swatch.BorderSizePixel = 0
	swatch.BackgroundColor3 = color
	swatch.AnchorPoint = Vector2.new(0, 0.5)
	swatch.Position = UDim2.new(0, 0, 0.5, 0)
	swatch.Size = UDim2.fromOffset(10, 10)
	corner(swatch, 3)
	swatch.Parent = row
	local l = label(row, text, FONT_UI, 11, COLORS.Muted)
	l.Position = UDim2.fromOffset(18, 0)
	l.Size = UDim2.new(1, -18, 1, 0)
	row.Parent = parent
end

---------------------------------------------------------------------------
-- CLIENT
---------------------------------------------------------------------------
function TestTools.StartClient(Client: any)
	local localPlayer = Players.LocalPlayer
	local folder = ReplicatedStorage:WaitForChild("HitboxPlusRemotes", 30)
	local found = if folder then folder:WaitForChild("Debug", 30) else nil
	if not found or not found:IsA("RemoteEvent") then
		Logger.Warn("Test tools: Debug remote missing (is TestingMode on for the server too?)")
		return
	end
	local remote: RemoteEvent = found

	local vf = Instance.new("Folder")
	vf.Name = "HitboxPlusTestVisuals" -- created by the client: exists only on this screen
	vf.Parent = workspace
	visuals = vf

	local mode: Mode = "Plus"
	local viewOn = true
	local boxes: { [Player]: { plus: BoxHandleAdornment, roblox: BoxHandleAdornment } } = {}

	-- UI ------------------------------------------------------------------
	local gui = Instance.new("ScreenGui")
	gui.Name = "HitboxPlusTest"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 50
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BorderSizePixel = 0
	panel.BackgroundColor3 = COLORS.Bg
	panel.BackgroundTransparency = 0.08
	panel.Position = UDim2.fromOffset(12, 12)
	panel.Size = UDim2.fromOffset(244, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	corner(panel, 8)
	stroke(panel, COLORS.Stroke)
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 12), UDim.new(0, 12)
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
	pad.Parent = panel
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = panel

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 20)
	header.LayoutOrder = 1
	label(header, "HITBOX PLUS", FONT_BOLD, 14, COLORS.Text).Size = UDim2.new(1, 0, 1, 0)
	local tag = label(header, "TEST BUILD", FONT_BOLD, 10, COLORS.Bg)
	tag.TextXAlignment = Enum.TextXAlignment.Center
	tag.BackgroundTransparency = 0
	tag.BackgroundColor3 = COLORS.Query
	tag.AnchorPoint = Vector2.new(1, 0.5)
	tag.Position = UDim2.new(1, 0, 0.5, 0)
	tag.Size = UDim2.fromOffset(74, 18)
	corner(tag, 999)
	header.Parent = panel

	local stats = label(panel, "", FONT_MONO, 12, COLORS.Text)
	stats.Size = UDim2.new(1, 0, 0, 0)
	stats.AutomaticSize = Enum.AutomaticSize.Y
	stats.TextYAlignment = Enum.TextYAlignment.Top
	stats.RichText = true
	stats.LayoutOrder = 2

	local modeText: TextLabel
	local viewText: TextLabel

	local function refresh()
		modeText.Text = `Mode: <b>{MODE_NAME[mode]}</b>`
		viewText.Text = `Hitboxes: <b>{if viewOn then "On" else "Off"}</b>`
	end

	local function setMode(m: Mode)
		mode = m
		Client._SetMode(m)
		remote:FireServer("mode", m)
		refresh()
	end

	local function setView(on: boolean)
		viewOn = on
		remote:FireServer("view", on)
		if not on then
			for _, pair in boxes do
				pair.plus.Visible = false
				pair.roblox.Visible = false
			end
		end
		refresh()
	end

	modeText = button(panel, 3, Config.TestModeKey.Name, function()
		setMode(if mode == "Plus" then "Default" else "Plus")
	end)
	viewText = button(panel, 4, Config.TestHitboxKey.Name, function()
		setView(not viewOn)
	end)

	local legend = Instance.new("Frame")
	legend.BackgroundTransparency = 1
	legend.BorderSizePixel = 0
	legend.Size = UDim2.new(1, 0, 0, 0)
	legend.AutomaticSize = Enum.AutomaticSize.Y
	legend.LayoutOrder = 5
	local legendList = Instance.new("UIListLayout")
	legendList.Padding = UDim.new(0, 2)
	legendList.Parent = legend
	legendRow(legend, COLORS.Plus, "Hitbox Plus position (60 Hz)")
	legendRow(legend, COLORS.Roblox, "Roblox default position (server)")
	legendRow(legend, COLORS.Query, "Attack hitbox checked by server")
	legendRow(legend, COLORS.Hit, "Target hit")
	legendRow(legend, COLORS.Miss, "Target missed")
	legend.Parent = panel

	local foot = label(panel, "Release: Config.TestingMode = false", FONT_UI, 10, COLORS.Muted)
	foot.LayoutOrder = 6

	panel.Parent = gui
	gui.Parent = localPlayer:WaitForChild("PlayerGui")

	-- input -----------------------------------------------------------------
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return -- typing in chat etc.
		end
		if input.KeyCode == Config.TestModeKey then
			setMode(if mode == "Plus" then "Default" else "Plus")
		elseif input.KeyCode == Config.TestHitboxKey then
			setView(not viewOn)
		end
	end)

	-- visuals -----------------------------------------------------------------
	local size = Config.CharacterHitboxSize
	local offset = Config.CharacterHitboxOffset

	Client._onRender = function()
		if not viewOn then
			return
		end
		for _, target in Client._GetDebugTargets() do
			local pair = boxes[target.player]
			if not pair then
				pair = { plus = makeBox(COLORS.Plus, 0.55), roblox = makeBox(COLORS.Roblox, 0.6) }
				pair.plus.Size, pair.roblox.Size = size, size
				boxes[target.player] = pair
			end
			local plus, roblox = target.plus, target.roblox
			pair.plus.Visible = plus ~= nil
			if plus then
				pair.plus.CFrame = plus * offset
			end
			pair.roblox.Visible = roblox ~= nil
			if roblox then
				pair.roblox.CFrame = roblox * offset
			end
		end
	end

	Players.PlayerRemoving:Connect(function(player: Player)
		local pair = boxes[player]
		if pair then
			pair.plus:Destroy()
			pair.roblox:Destroy()
			boxes[player] = nil
		end
	end)

	remote.OnClientEvent:Connect(function(kind: unknown, data: any)
		if kind ~= "query" or type(data) ~= "table" or not viewOn then
			return
		end
		flash(data.kind, data.cf, data.size, COLORS.Query)
		for _, t in data.targets do
			flash("box", t.cf, t.size, if t.hit then COLORS.Hit else COLORS.Miss)
		end
	end)

	-- stats -------------------------------------------------------------------
	task.spawn(function()
		while gui.Parent do
			local s = Client.GetStats()
			stats.Text = string.format(
				'Mode     <font color="#%s">%s</font>\nDelay    %d ms\nJitter   %d ms\nDownload %.1f KB/s\nPlayers  %d',
				(if mode == "Plus" then COLORS.Plus else COLORS.Roblox):ToHex(),
				MODE_NAME[mode],
				s.delayMs,
				s.jitterMs,
				s.kbpsIn,
				s.tracked
			)
			task.wait(0.25)
		end
	end)

	refresh()
	setView(true) -- tell the server we want the blue boxes + attack flashes
	Logger.Info("Test tools ready: %s = Roblox default / Hitbox Plus, %s = hitboxes", Config.TestModeKey.Name, Config.TestHitboxKey.Name)
end

return TestTools
