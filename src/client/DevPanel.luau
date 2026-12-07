-- Dev panel: a "🛠 DEV" button in the bottom-left corner, shown only to devs (the server decides;
-- see Server/DevTools). Opens a card with:
--   FORCE GAMEMODE  pick a trend and every roulette spin on the server lands on it, or 🎲 Random
--   VIEW CUTSCENE   play a cutscene with YOU in it (seated across from a bot at the nearest empty
--                   table), as the winner or the loser
--   SOUND           mute the whole game on your screen (client/Mute), for testing
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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
	local rows = #data.trends + 1 + #data.cutscenes + 1
	local height = 64 + rows * (ROW_HEIGHT + 6) + 3 * 28 + 30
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
end

function DevPanel.start()
	DevRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Access" and not built then
			build(data)
		elseif kind == "Forced" then
			forced = data
			if built then
				refreshForced()
			end
		elseif kind == "Toast" and built then
			toast(data)
		end
	end)
	DevRemote:FireServer("Hello") -- the server only answers devs
end

return DevPanel
