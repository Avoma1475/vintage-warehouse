-- Dev panel: a "🛠 DEV" button in the bottom-left corner, shown only to devs (the server decides;
-- see Server/DevTools). Opens a card with:
--   FORCE GAMEMODE  pick a trend and every roulette spin on the server lands on it, or 🎲 Random
--   VIEW CUTSCENE   play a cutscene with YOU in it (seated across from a bot at the nearest empty
--                   table), as the winner or the loser
--   SOUND           mute the whole game on your screen (client/Mute), for testing
--   TEST TOOLS      ✈️ flight (WASD where you look, Space up, Ctrl down, Shift fast), 👻 noclip, and
--                   ♾️ infinite hits (server-wide: matches never end). Flight and noclip pause while
--                   you're seated or ragdolled, so matches still work.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)
local Mute = require(script.Parent.Mute)

local DevRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Dev")

local DevPanel = {}

local localPlayer = Players.LocalPlayer
local new = Style.new

local DEV_COLOR = Color3.fromRGB(150, 96, 255)
local ROW_HEIGHT = 34

local built = false
local panel: Frame
local panelScale: UIScale
local open = false
local trendButtons: { [string]: TextButton } = {} -- "" = Random
local forced: string? = nil
local toastLabel: TextLabel
local toggles: { [string]: TextButton } = {}
local state = { Fly = false, Noclip = false, Infinite = false }

local function hover(button: GuiButton, scale: UIScale)
	button.MouseEnter:Connect(function()
		Motion.target(scale, 0.55, 5, { Scale = 1.05 })
	end)
	button.MouseLeave:Connect(function()
		Motion.target(scale, 0.55, 5, { Scale = 1 })
	end)
end

-- A pill-shaped option button.
local function option(text: string, parent: Instance, onClick: () -> ()): TextButton
	local button = new("TextButton", {
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		BackgroundColor3 = Style.White,
		AutoButtonColor = false,
		FontFace = Style.Body,
		TextSize = 18,
		TextColor3 = Style.Navy,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = text,
		Parent = parent,
	}, {
		Style.corner(12),
		Style.stroke(2, Style.Navy, true),
		new("UIPadding", { PaddingLeft = UDim.new(0, 12) }),
	})
	local scale = new("UIScale", { Parent = button })
	hover(button, scale)
	button.Activated:Connect(onClick)
	return button
end

local function header(text: string, parent: Instance)
	new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		FontFace = Style.Title,
		TextSize = 20,
		TextColor3 = DEV_COLOR,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = text,
		Parent = parent,
	})
end

local function refreshForced()
	for id, button in trendButtons do
		local on = (id == "" and forced == nil) or id == forced
		button.BackgroundColor3 = if on then Style.Colors.Win else Style.White
		button.TextColor3 = if on then Style.White else Style.Navy
	end
end

local function refreshToggles()
	for name, button in toggles do
		local on = state[name]
		button.BackgroundColor3 = if on then Style.Colors.Win else Style.White
		button.TextColor3 = if on then Style.White else Style.Navy
	end
end

local function toast(message: string)
	toastLabel.Text = message
	toastLabel.TextTransparency = 0
	local text = message
	task.delay(3, function()
		if toastLabel.Text == text then
			toastLabel.TextTransparency = 1
		end
	end)
end

local function setOpen(value: boolean)
	open = value
	panel.Visible = true
	Motion.target(panelScale, if open then 0.6 else 0.9, 5, { Scale = if open then 1 else 0 })
	if not open then
		task.delay(0.25, function()
			if not open then
				panel.Visible = false
			end
		end)
	end
end

local function build(data)
	built = true
	local gui = new("ScreenGui", {
		Name = "DevPanel",
		ResetOnSpawn = false,
		DisplayOrder = 20,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})

	-- The corner button (above the "stand up" hint that sits in the very corner during matches).
	local holder = new("Frame", {
		Size = UDim2.fromOffset(104, 48),
		Position = UDim2.new(0, 14, 1, -52),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	local scale = new("UIScale", { Parent = holder })
	local chunky =
		Style.chunky({ Color = DEV_COLOR, Size = UDim2.fromScale(1, 1), Depth = 5, Radius = 14, Parent = holder })
	Style.text({
		Size = UDim2.new(1, -14, 1, -12),
		Position = UDim2.fromOffset(7, 4),
		Text = "🛠 DEV",
		Parent = chunky.Face,
	}, 2)
	local button = new("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 10,
		Parent = holder,
	})
	hover(button, scale)
	button.Activated:Connect(function()
		setOpen(not open)
	end)

	-- The card above it.
	local rows = #data.trends + 1 + #data.cutscenes + 4
	local height = 64 + rows * (ROW_HEIGHT + 6) + 4 * 28 + 30
	panel = new("Frame", {
		Size = UDim2.fromOffset(290, height),
		Position = UDim2.new(0, 14, 1, -110),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundColor3 = Color3.fromRGB(245, 246, 255),
		Visible = false,
		Parent = gui,
	}, { Style.corner(18), Style.stroke(3, Style.Navy, true) })
	panelScale = new("UIScale", { Scale = 0, Parent = panel })
	new("TextLabel", {
		Size = UDim2.new(1, -24, 0, 30),
		Position = UDim2.fromOffset(12, 8),
		BackgroundTransparency = 1,
		FontFace = Style.Title,
		TextSize = 26,
		TextColor3 = Style.Navy,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "🛠 DEV TOOLS",
		Parent = panel,
	})
	local list = new("Frame", {
		Size = UDim2.new(1, -24, 1, -80),
		Position = UDim2.fromOffset(12, 44),
		BackgroundTransparency = 1,
		Parent = panel,
	}, {
		new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})

	header("FORCE GAMEMODE", list)
	trendButtons[""] = option("🎲 Random (normal)", list, function()
		DevRemote:FireServer("ForceTrend", nil)
	end)
	for _, trend in data.trends do
		trendButtons[trend.Id] = option(`{trend.Emoji} {trend.Name}`, list, function()
			DevRemote:FireServer("ForceTrend", trend.Id)
		end)
	end
	header("VIEW CUTSCENE", list)
	-- One row per cutscene: its name, then "you win" / "you lose" buttons. Either one sits you down
	-- across from a bot and plays it with you in it.
	for _, cut in data.cutscenes do
		local row = new("Frame", {
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			BackgroundTransparency = 1,
			Parent = list,
		})
		new("TextLabel", {
			Size = UDim2.new(1, -140, 1, 0),
			BackgroundTransparency = 1,
			FontFace = Style.Body,
			TextSize = 17,
			TextColor3 = Style.Navy,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Text = cut.Name,
			Parent = row,
		})
		for i, choice in { { "win", "😎 Win", Style.Colors.Win }, { "lose", "😱 Lose", Style.Colors.Lose } } do
			local pick = new("TextButton", {
				Size = UDim2.fromOffset(64, ROW_HEIGHT),
				Position = UDim2.new(1, -(64 + 6) * (3 - i) + 6, 0, 0),
				BackgroundColor3 = choice[3],
				AutoButtonColor = false,
				FontFace = Style.Body,
				TextSize = 16,
				TextColor3 = Style.White,
				Text = choice[2],
				Parent = row,
			}, { Style.corner(12), Style.stroke(2, Style.Navy, true) })
			hover(pick, new("UIScale", { Parent = pick }))
			pick.Activated:Connect(function()
				DevRemote:FireServer("ViewCutscene", cut.Id, choice[1])
				setOpen(false)
			end)
		end
	end

	header("SOUND", list)
	local soundButton: TextButton
	local function refreshSound()
		local on = not Mute.isMuted()
		soundButton.Text = if on then "🔊 Sound: ON" else "🔇 Sound: OFF"
		soundButton.BackgroundColor3 = if on then Style.White else Style.Colors.Lose
		soundButton.TextColor3 = if on then Style.Navy else Style.White
	end
	soundButton = option("", list, function()
		Mute.setSoundOn(Mute.isMuted())
	end)
	Mute.changed(refreshSound)
	refreshSound()
	header("TEST TOOLS", list)
	toggles.Fly = option("✈️ Flight", list, function()
		state.Fly = not state.Fly
		refreshToggles()
	end)
	toggles.Noclip = option("👻 Noclip", list, function()
		state.Noclip = not state.Noclip
		refreshToggles()
	end)
	toggles.Infinite = option("♾️ Infinite hits", list, function()
		DevRemote:FireServer("InfiniteHits", not state.Infinite)
	end)

	toastLabel = new("TextLabel", {
		Size = UDim2.new(1, -24, 0, 26),
		Position = UDim2.new(0, 12, 1, -32),
		BackgroundTransparency = 1,
		FontFace = Style.Body,
		TextSize = 15,
		TextWrapped = true,
		TextColor3 = Style.Navy,
		TextTransparency = 1,
		Text = "",
		Parent = panel,
	})

	forced = data.forced
	refreshForced()
	state.Infinite = data.infinite == true
	refreshToggles()
end

-- Flight and noclip run on your own client (you own your character's physics). Both pause while
-- you're seated or ragdolled, so a match can still sit you down and fling you.
local FLY_SPEED, FLY_FAST = 60, 160
local flyVelocity: LinearVelocity? = nil
local flyAlign: AlignOrientation? = nil
local noclipped: { [BasePart]: boolean } = {}

local function stopFlying()
	if flyVelocity then
		local attachment = flyVelocity.Attachment0
		if attachment then
			attachment:Destroy() -- takes the constraints with it
		end
		flyVelocity, flyAlign = nil, nil
	end
end

local function unclip()
	for part in noclipped do
		if part.Parent then
			part.CanCollide = true
		end
	end
	table.clear(noclipped)
end

local function testTools()
	RunService.Stepped:Connect(function()
		local character = localPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local free = humanoid ~= nil
			and humanoid.SeatPart == nil
			and humanoid:GetState() ~= Enum.HumanoidStateType.Physics
		-- Noclip: switch collisions off every step (the humanoid keeps turning some back on). The
		-- humanoid still stands on floors, so you walk through walls without falling through the ground.
		if state.Noclip and free and character then
			for _, part in character:GetDescendants() do
				if part:IsA("BasePart") and part.CanCollide then
					part.CanCollide = false
					noclipped[part] = true
				end
			end
		elseif next(noclipped) then
			unclip()
		end
	end)
	RunService.Heartbeat:Connect(function()
		local character = localPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local free = humanoid ~= nil
			and humanoid.SeatPart == nil
			and humanoid:GetState() ~= Enum.HumanoidStateType.Physics
		if not (state.Fly and free and root and humanoid) then
			stopFlying()
			return
		end
		if not flyVelocity or not flyVelocity.Parent or flyVelocity.Parent.Parent ~= root then
			stopFlying()
			local attachment = Instance.new("Attachment")
			attachment.Name = "DevFly"
			attachment.Parent = root
			local velocity = Instance.new("LinearVelocity")
			velocity.Attachment0 = attachment
			velocity.MaxForce = math.huge
			velocity.RelativeTo = Enum.ActuatorRelativeTo.World
			velocity.Parent = attachment
			local align = Instance.new("AlignOrientation")
			align.Mode = Enum.OrientationAlignmentMode.OneAttachment
			align.Attachment0 = attachment
			align.MaxTorque = math.huge
			align.Responsiveness = 30
			align.Parent = attachment
			flyVelocity, flyAlign = velocity, align
		end
		-- WASD moves where the camera looks (MoveDirection is already camera-relative); looking up or
		-- down while moving forward climbs or dives. Space / Ctrl go straight up / down.
		local look = workspace.CurrentCamera.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = if flat.Magnitude > 0.01 then flat.Unit else Vector3.zAxis
		local move = humanoid.MoveDirection
		local climb = move:Dot(flat) * look.Y
			+ (if UserInputService:IsKeyDown(Enum.KeyCode.Space) then 1 else 0)
			- (if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then 1 else 0)
		local dir = move + Vector3.yAxis * climb
		if dir.Magnitude > 1 then
			dir = dir.Unit
		end
		local fast = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
		local velocity = flyVelocity :: LinearVelocity
		local align = flyAlign :: AlignOrientation
		velocity.VectorVelocity = dir * (if fast then FLY_FAST else FLY_SPEED)
		align.CFrame = CFrame.lookAt(Vector3.zero, flat)
	end)
end

function DevPanel.start()
	testTools()
	DevRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Access" and not built then
			build(data)
		elseif kind == "Forced" then
			forced = data
			if built then
				refreshForced()
			end
		elseif kind == "Infinite" then
			state.Infinite = data == true
			if built then
				refreshToggles()
			end
		elseif kind == "Toast" and built then
			toast(data)
		end
	end)
	DevRemote:FireServer("Hello") -- the server only answers devs
end

return DevPanel
