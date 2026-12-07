-- Match HUD in the bright, playful style. Everything moves on springs (Motion):
--   * waiting pill while you sit alone
--   * versus bar with avatar headshots and 3 hit pips per player
--   * the trend roulette and trend minigames (TrendUI)
--   * for the RPS trend: bouncy countdown words, a draining timer bar and three chunky cards
--   * a reveal where both results fly in and a result ribbon drops
--   * victim vignette, victory/defeat screen with confetti, toasts
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Oklab = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Oklab"))
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)
local MatchFx = require(script.Parent.MatchFx)
local Sfx = require(script.Parent.Sfx)
local TrendUI = require(script.Parent.TrendUI)
local MatchClock = require(script.Parent.MatchClock)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote: RemoteEvent = Remotes:WaitForChild("Match")
local ChooseRemote: RemoteEvent = Remotes:WaitForChild("Choose")

local localPlayer = Players.LocalPlayer
local new, text = Style.new, Style.text

local MatchUI = {}

local WORD_COLORS = { Style.Colors.Rock, Style.Colors.Paper, Style.Colors.Scissors, Style.Colors.Gold }
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local gui: ScreenGui
local root: Frame -- scaled for small screens
local ui = {} :: { [string]: any }
local cards: { [string]: { Chunky: Style.Chunky, Scale: UIScale, Dim: Frame, Check: Frame } } = {}
local selected: string? = nil
local choosing = false
local roundToken = 0
local inMatch = false
local hitsToWin = Config.HitsToWin

------------------------------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------------------------------
local function popIn(scale: UIScale, from: number?)
	scale.Scale = from or 0.3
	Motion.target(scale, 0.5, 4, { Scale = 1 })
end

local function headshot(image: ImageLabel, emoji: TextLabel, userId: number?)
	image.Image = ""
	emoji.Visible = userId == nil
	if not userId then
		return
	end
	task.spawn(function()
		local ok, content = pcall(function()
			return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
		end)
		if ok then
			image.Image = content
		else
			emoji.Visible = true
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Build
------------------------------------------------------------------------------------------------
local function buildPlayerCard(side: "Left" | "Right", ring: Color3)
	local isLeft = side == "Left"
	local chunky = Style.chunky({
		Name = side .. "Card",
		Color = Style.Colors.Card,
		Size = UDim2.fromOffset(250, 96),
		Position = if isLeft then UDim2.fromScale(0, 0) else UDim2.fromScale(1, 0),
		AnchorPoint = if isLeft then Vector2.new(0, 0) else Vector2.new(1, 0),
		Depth = 6,
		Radius = 22,
		Parent = ui.Versus,
	})
	local face = chunky.Face
	local avatar = new("Frame", {
		Size = UDim2.fromOffset(70, 70),
		Position = if isLeft then UDim2.new(0, 10, 0.5, 0) else UDim2.new(1, -10, 0.5, 0),
		AnchorPoint = if isLeft then Vector2.new(0, 0.5) else Vector2.new(1, 0.5),
		BackgroundColor3 = Style.lighter(ring, 0.55),
		Parent = face,
	}, { Style.corner(), Style.stroke(4, ring, true) })
	local image = new("ImageLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = avatar,
	}, { Style.corner() })
	local emoji = text({ Size = UDim2.fromScale(0.75, 0.75), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), Text = "🤖", Parent = avatar }, 0)
	local name = text({
		Size = UDim2.new(1, -100, 0, 30),
		Position = if isLeft then UDim2.fromOffset(88, 12) else UDim2.new(0, 12, 0, 12),
		TextXAlignment = if isLeft then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right,
		TextColor3 = Style.Navy,
		Parent = face,
	}, 0)
	local pipRow = new("Frame", {
		Size = UDim2.new(1, -100, 0, 30),
		Position = if isLeft then UDim2.fromOffset(88, 48) else UDim2.new(0, 12, 0, 48),
		BackgroundTransparency = 1,
		Parent = face,
	}, {
		new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = if isLeft then Enum.HorizontalAlignment.Left else Enum.HorizontalAlignment.Right,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	return { Chunky = chunky, Image = image, Emoji = emoji, Name = name, Pips = pipRow, Ring = ring, Pip = {} }
end

local function buildPips(card, count: number)
	for _, pip in card.Pip do
		pip.Frame:Destroy()
	end
	card.Pip = {}
	for i = 1, count do
		local frame = new("Frame", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(30, 30),
			BackgroundColor3 = Color3.fromRGB(225, 228, 240),
			Parent = card.Pips,
		}, { Style.corner(), Style.stroke(3, nil, true) })
		local star = text({
			Size = UDim2.fromScale(0.9, 0.9),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Text = "★",
			TextColor3 = Style.Colors.Gold,
			Visible = false,
			Parent = frame,
		}, 2)
		local scale = new("UIScale", { Parent = frame })
		card.Pip[i] = { Frame = frame, Star = star, Scale = scale, Filled = false }
	end
end

local function setPips(card, hits: number)
	for i, pip in card.Pip do
		local filled = i <= hits
		if filled and not pip.Filled then
			pip.Frame.BackgroundColor3 = card.Ring
			pip.Star.Visible = true
			pip.Scale.Scale = 2
			Motion.target(pip.Scale, 0.35, 3.5, { Scale = 1 })
		elseif not filled then
			pip.Frame.BackgroundColor3 = Color3.fromRGB(225, 228, 240)
			pip.Star.Visible = false
		end
		pip.Filled = filled
	end
end

local function buildCard(choice: string, order: number)
	local color = Style.Colors[choice]
	local holder = new("Frame", {
		Name = choice,
		LayoutOrder = order,
		Size = UDim2.fromOffset(150, 182),
		BackgroundTransparency = 1,
		Parent = ui.Cards,
	})
	local scale = new("UIScale", { Parent = holder })
	local chunky = Style.chunky({ Color = color, Size = UDim2.fromScale(1, 1), Depth = 9, Radius = 26, Parent = holder })
	local face = chunky.Face
	text({
		Size = UDim2.fromScale(0.78, 0.56),
		Position = UDim2.fromScale(0.5, 0.06),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = Config.Icons[choice],
		Parent = face,
	}, 0)
	text({
		Size = UDim2.new(0.86, 0, 0.2, 0),
		Position = UDim2.fromScale(0.5, 0.72),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = string.upper(choice),
		Parent = face,
	}, 3)
	if not isTouch then
		new("Frame", {
			Size = UDim2.fromOffset(30, 30),
			Position = UDim2.fromOffset(-8, -8),
			BackgroundColor3 = Style.Navy,
			Parent = face,
		}, {
			Style.corner(),
			Style.stroke(3, Style.White, true),
			text({ Size = UDim2.fromScale(0.7, 0.7), Position = UDim2.fromScale(0.5, 0.52), AnchorPoint = Vector2.new(0.5, 0.5), Text = tostring(order) }, 0),
		})
	end
	local check = new("Frame", {
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.new(1, 10, 0, -12),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = Style.Colors.Win,
		Visible = false,
		ZIndex = 5,
		Parent = holder,
	}, {
		Style.corner(),
		Style.stroke(4, nil, true),
		text({ Size = UDim2.fromScale(0.7, 0.7), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), Text = "✓", ZIndex = 6 }, 2),
		new("UIScale"),
	})
	local dim = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Style.Navy,
		BackgroundTransparency = 1,
		ZIndex = 4,
		Parent = face,
	}, { Style.corner(26) })
	local button = new("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 10,
		Parent = holder,
	})

	local entry = { Chunky = chunky, Scale = scale, Dim = dim, Check = check }
	cards[choice] = entry

	local function hover(on: boolean)
		if choosing and selected ~= choice then
			Motion.target(scale, 0.55, 5, { Scale = if on then 1.07 else 1 })
		end
	end
	button.MouseEnter:Connect(function()
		hover(true)
	end)
	button.MouseLeave:Connect(function()
		hover(false)
		Motion.target(face, 0.6, 6, { Position = UDim2.fromOffset(0, 0) })
	end)
	button.MouseButton1Down:Connect(function()
		if choosing then
			Motion.target(face, 0.6, 7, { Position = UDim2.fromOffset(0, chunky.Depth * 0.8) })
		end
	end)
	button.MouseButton1Up:Connect(function()
		Motion.target(face, 0.45, 5, { Position = UDim2.fromOffset(0, 0) })
	end)
	button.Activated:Connect(function()
		MatchUI.choose(choice)
	end)
end

local function build()
	gui = new("ScreenGui", {
		Name = "MatchUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	root = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = gui })

	-- Victim vignette (four soft red edges)
	ui.Vignette = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = root })
	for i, spec in {
		{ UDim2.fromScale(1, 0.3), UDim2.fromScale(0, 0), 90 },
		{ UDim2.fromScale(1, 0.3), UDim2.fromScale(0, 0.7), -90 },
		{ UDim2.fromScale(0.25, 1), UDim2.fromScale(0, 0), 0 },
		{ UDim2.fromScale(0.25, 1), UDim2.fromScale(0.75, 0), 180 },
	} do
		new("Frame", {
			Name = "Edge" .. i,
			Size = spec[1],
			Position = spec[2],
			BackgroundColor3 = Style.Colors.Lose,
			BorderSizePixel = 0,
			Parent = ui.Vignette,
		}, {
			new("UIGradient", {
				Rotation = spec[3],
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) }),
			}),
		})
	end

	-- Content scaled down on small screens
	local content = new("Frame", { Name = "Content", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = root })
	ui.Scale = new("UIScale", { Parent = content })
	local function rescale()
		local view = workspace.CurrentCamera.ViewportSize
		ui.Scale.Scale = math.clamp(math.min(view.X / 900, view.Y / 640), 0.55, 1.15)
	end
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()
	-- UIScale shrinks around the top-left; keep a centred inner frame so things stay centred.
	local inner = new("Frame", {
		Name = "Inner",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = content,
	})
	ui.Inner = inner
	local function recentre()
		local s = ui.Scale.Scale
		inner.Size = UDim2.fromScale(1 / s, 1 / s)
	end
	ui.Scale:GetPropertyChangedSignal("Scale"):Connect(recentre)
	recentre()
	TrendUI.mount(inner)

	-- Waiting pill
	ui.Waiting = Style.chunky({
		Name = "Waiting",
		Color = Style.Colors.VS,
		Size = UDim2.fromOffset(420, 78),
		Position = UDim2.new(0.5, 0, 0, -120),
		AnchorPoint = Vector2.new(0.5, 0),
		Radius = 26,
		Parent = inner,
	})
	ui.WaitingTitle = text({ Size = UDim2.new(1, -30, 0, 34), Position = UDim2.fromOffset(15, 6), Text = "WAITING FOR AN OPPONENT", Parent = ui.Waiting.Face })
	ui.WaitingSub = text({
		Size = UDim2.new(1, -30, 0, 24),
		Position = UDim2.fromOffset(15, 40),
		FontFace = Style.Body,
		Text = "",
		Parent = ui.Waiting.Face,
	}, 2)

	-- Versus bar
	ui.Versus = new("Frame", {
		Name = "Versus",
		Size = UDim2.fromOffset(640, 104),
		Position = UDim2.new(0.5, 0, 0, -160),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Parent = inner,
	})
	ui.Left = buildPlayerCard("Left", Style.Colors.You)
	ui.Right = buildPlayerCard("Right", Style.Colors.Them)
	local vs = Style.burst({ Color = Style.Colors.VS, Size = UDim2.fromOffset(112, 112), Position = UDim2.new(0.5, 0, 0.45, 0), Parent = ui.Versus, Points = 3 })
	ui.VsBurst = vs
	text({ Size = UDim2.fromScale(0.62, 0.42), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), Text = "VS", ZIndex = 4, Parent = vs }, 4)
	ui.FirstTo = text({
		Size = UDim2.fromOffset(240, 26),
		Position = UDim2.new(0.5, 0, 1, 8),
		AnchorPoint = Vector2.new(0.5, 0),
		FontFace = Style.Body,
		Text = "",
		Parent = ui.Versus,
	}, 3)

	-- Countdown word
	ui.Word = text({
		Name = "Word",
		Size = UDim2.fromScale(0.7, 0.15),
		Position = UDim2.fromScale(0.5, 0.36),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Parent = inner,
	}, 6)
	ui.WordScale = new("UIScale", { Parent = ui.Word })

	-- Choice cards + timer
	ui.CardsArea = new("Frame", {
		Name = "CardsArea",
		Size = UDim2.new(0, 520, 0, 250),
		Position = UDim2.new(0.5, 0, 1, 300),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		Parent = inner,
	})
	local timer = Style.chunky({ Color = Color3.fromRGB(235, 238, 248), Size = UDim2.new(0, 420, 0, 30), Position = UDim2.new(0.5, 0, 0, 0), AnchorPoint = Vector2.new(0.5, 0), Depth = 5, Radius = 14, Parent = ui.CardsArea })
	ui.TimerFill = new("Frame", {
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.fromOffset(4, 4),
		BackgroundColor3 = Style.Colors.Win,
		BorderSizePixel = 0,
		Parent = timer.Face,
	}, { Style.corner(10) })
	ui.Cards = new("Frame", {
		Name = "Cards",
		Size = UDim2.new(1, 0, 0, 190),
		Position = UDim2.new(0, 0, 1, 0),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = 1,
		Parent = ui.CardsArea,
	}, {
		new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			Padding = UDim.new(0, 20),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, choice in Config.Choices do
		buildCard(choice, i)
	end

	-- Reveal: two throws fly in, ribbon drops
	ui.Reveal = new("Frame", { Name = "Reveal", Size = UDim2.fromOffset(560, 330), Position = UDim2.fromScale(0.5, 0.52), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Visible = false, Parent = inner })
	local function throwCard(side: string)
		local c = Style.chunky({
			Name = side,
			Color = Style.Colors.Rock,
			Size = UDim2.fromOffset(150, 170),
			Position = if side == "Mine" then UDim2.new(0.5, -110, 0, 10) else UDim2.new(0.5, 110, 0, 10),
			AnchorPoint = Vector2.new(0.5, 0),
			Depth = 8,
			Radius = 26,
			Parent = ui.Reveal,
		})
		local icon = text({ Size = UDim2.fromScale(0.8, 0.62), Position = UDim2.fromScale(0.5, 0.06), AnchorPoint = Vector2.new(0.5, 0), Parent = c.Face }, 0)
		local who = text({ Size = UDim2.fromScale(0.86, 0.2), Position = UDim2.fromScale(0.5, 0.74), AnchorPoint = Vector2.new(0.5, 0), Parent = c.Face })
		return { Chunky = c, Icon = icon, Who = who }
	end
	ui.Mine = throwCard("Mine")
	ui.Theirs = throwCard("Theirs")
	local mini = Style.burst({ Color = Style.Colors.VS, Size = UDim2.fromOffset(64, 64), Position = UDim2.new(0.5, 0, 0, 92), Parent = ui.Reveal, Points = 3 })
	text({ Size = UDim2.fromScale(0.6, 0.44), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), Text = "VS", ZIndex = 4, Parent = mini }, 3)
	ui.Ribbon = Style.chunky({
		Name = "Ribbon",
		Color = Style.Colors.Win,
		Size = UDim2.fromOffset(440, 110),
		Position = UDim2.new(0.5, 0, 0, 205),
		AnchorPoint = Vector2.new(0.5, 0),
		Depth = 8,
		Radius = 24,
		Parent = ui.Reveal,
	})
	ui.RibbonScale = new("UIScale", { Parent = ui.Ribbon.Holder })
	ui.RibbonTitle = text({ Size = UDim2.new(1, -24, 0, 54), Position = UDim2.fromOffset(12, 8), Parent = ui.Ribbon.Face }, 4)
	ui.RibbonSub = text({ Size = UDim2.new(1, -24, 0, 30), Position = UDim2.fromOffset(12, 62), FontFace = Style.Body, Parent = ui.Ribbon.Face }, 3)

	-- Role pill during the hit
	ui.Role = Style.chunky({ Name = "Role", Color = Style.Colors.Lose, Size = UDim2.fromOffset(360, 66), Position = UDim2.new(0.5, 0, 1, 120), AnchorPoint = Vector2.new(0.5, 1), Radius = 24, Parent = inner })
	ui.RoleText = text({ Size = UDim2.new(1, -24, 1, -14), Position = UDim2.fromOffset(12, 7), Parent = ui.Role.Face }, 3)

	-- End screen
	ui.End = new("Frame", { Name = "End", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Style.Navy, BackgroundTransparency = 1, Visible = false, ZIndex = 20, Parent = root })
	ui.EndBurst = Style.burst({ Color = Style.Colors.Gold, Size = UDim2.fromOffset(520, 520), Position = UDim2.fromScale(0.5, 0.45), Parent = ui.End, Points = 4 })
	ui.EndBurst.ZIndex = 21
	ui.EndBurstScale = new("UIScale", { Parent = ui.EndBurst })
	ui.EndTitle = text({ Size = UDim2.fromScale(0.8, 0.16), Position = UDim2.fromScale(0.5, 0.42), AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = 30, Parent = ui.End }, 7)
	ui.EndTitleScale = new("UIScale", { Parent = ui.EndTitle })
	ui.EndSub = text({ Size = UDim2.fromScale(0.6, 0.06), Position = UDim2.fromScale(0.5, 0.54), AnchorPoint = Vector2.new(0.5, 0.5), FontFace = Style.Body, ZIndex = 30, Parent = ui.End }, 4)
	ui.Confetti = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 25, Parent = ui.End })

	-- Toast + stand-up hint
	ui.Toast = Style.chunky({ Name = "Toast", Color = Style.Navy, Size = UDim2.fromOffset(340, 58), Position = UDim2.new(0.5, 0, 0, -100), AnchorPoint = Vector2.new(0.5, 0), Radius = 20, Parent = inner })
	ui.ToastText = text({ Size = UDim2.new(1, -24, 1, -14), Position = UDim2.fromOffset(12, 7), FontFace = Style.Body, Parent = ui.Toast.Face }, 2)

	-- Pause pill: a player got knocked out of their chair by another table, so the game waits.
	ui.Pause = Style.chunky({ Name = "Pause", Color = Style.Colors.Gold, Size = UDim2.fromOffset(420, 92), Position = UDim2.new(0.5, 0, 0, -140), AnchorPoint = Vector2.new(0.5, 0), Radius = 24, Parent = inner })
	ui.PauseTitle = text({ Size = UDim2.new(1, -24, 0, 42), Position = UDim2.fromOffset(12, 6), Text = "⏸ PAUSED", Parent = ui.Pause.Face }, 3)
	ui.PauseSub = text({ Size = UDim2.new(1, -24, 0, 30), Position = UDim2.fromOffset(12, 50), FontFace = Style.Body, Parent = ui.Pause.Face }, 2)
	ui.Hint = text({
		Size = UDim2.fromOffset(300, 26),
		Position = UDim2.new(0, 18, 1, -18),
		AnchorPoint = Vector2.new(0, 1),
		FontFace = Style.Body,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = if isTouch then "Tap JUMP to stand up" else "Press SPACE to stand up",
		Visible = false,
		Parent = inner,
	}, 2)

	-- Slowly spin the VS bursts
	RunService.RenderStepped:Connect(function(dt)
		if ui.Versus.Visible then
			vs.Rotation = (vs.Rotation + dt * 25) % 360
		end
		if ui.End.Visible then
			ui.EndBurst.Rotation = (ui.EndBurst.Rotation + dt * 18) % 360
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Screens
------------------------------------------------------------------------------------------------
local function showWaiting(seconds: number?)
	if inMatch then
		return
	end
	ui.WaitingSub.Text = if seconds then `A bot sits down in {seconds}...` else "Hang tight..."
	Motion.target(ui.Waiting.Holder, 0.6, 3, { Position = UDim2.new(0.5, 0, 0, 70) })
	ui.Hint.Visible = true
end

local function hideWaiting()
	Motion.target(ui.Waiting.Holder, 0.9, 3, { Position = UDim2.new(0.5, 0, 0, -120) })
end

local function toast(message: string)
	ui.ToastText.Text = message
	Motion.target(ui.Toast.Holder, 0.6, 3, { Position = UDim2.new(0.5, 0, 0, 70) })
	task.delay(1.8, function()
		if ui.ToastText.Text == message then
			Motion.target(ui.Toast.Holder, 0.9, 3, { Position = UDim2.new(0.5, 0, 0, -100) })
		end
	end)
end

-- Freezes every match timer (MatchClock) and shows who we're waiting on, with a countdown until
-- they're back. Resume (or leaving the match) unfreezes and hides it.
local pauseToken = 0
local function showPause(name: string, seconds: number, mine: boolean)
	pauseToken += 1
	local token = pauseToken
	MatchClock.pause()
	local who = if mine then "You got" else `{name} got`
	Motion.target(ui.Pause.Holder, 0.6, 3, { Position = UDim2.new(0.5, 0, 0, 190) })
	task.spawn(function()
		local ends = os.clock() + seconds
		while pauseToken == token do
			local left = math.ceil(ends - os.clock())
			ui.PauseSub.Text = if left > 0
				then `{who} knocked over! Back in {left}...`
				else `{who} knocked over! Getting back up...`
			task.wait(0.1)
		end
	end)
end

local function hidePause()
	pauseToken += 1
	MatchClock.resume()
	Motion.target(ui.Pause.Holder, 0.9, 3, { Position = UDim2.new(0.5, 0, 0, -140) })
end

local function showVersus(show: boolean)
	ui.Versus.Visible = true
	Motion.target(ui.Versus, if show then 0.62 else 0.9, 2.6, {
		Position = if show then UDim2.new(0.5, 0, 0, 64) else UDim2.new(0.5, 0, 0, -170),
	})
end

local function popWord(word: string, color: Color3)
	ui.Word.Text = word
	ui.Word.Visible = true
	ui.Word.TextColor3 = Style.White
	;(ui.Word:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = Style.darker(color, 0.35)
	ui.Word.TextColor3 = color
	ui.WordScale.Scale = 1.8
	ui.Word.Rotation = math.random(-10, 10)
	Motion.target(ui.WordScale, 0.42, 4.5, { Scale = 1 })
	Motion.target(ui.Word, 0.5, 3, { Rotation = 0 })
end

local function hideWord()
	Motion.target(ui.WordScale, 1, 5, { Scale = 0 })
	local token = roundToken
	task.delay(0.25, function()
		if roundToken == token then
			ui.Word.Visible = false
		end
	end)
end

local function refreshCards()
	for choice, card in cards do
		local isSelected = selected == choice
		local dimmed = selected ~= nil and not isSelected
		Motion.target(card.Dim, 1, 5, { BackgroundTransparency = if dimmed then 0.55 else 1 })
		Motion.target(card.Scale, 0.5, 4.5, { Scale = if isSelected then 1.12 elseif dimmed then 0.92 else 1 })
		card.Check.Visible = isSelected
		if isSelected then
			popIn(card.Check:FindFirstChildOfClass("UIScale") :: UIScale, 0.2)
		end
	end
end

local function showCards(show: boolean)
	Motion.target(ui.CardsArea, if show then 0.62 else 0.9, 2.8, {
		Position = if show then UDim2.new(0.5, 0, 1, -28) else UDim2.new(0.5, 0, 1, 300),
	})
	if show then
		for i, choice in Config.Choices do
			local card = cards[choice]
			card.Scale.Scale = 0.5
			task.delay((i - 1) * 0.06, function()
				Motion.target(card.Scale, 0.45, 4, { Scale = 1 })
			end)
		end
	end
end

function MatchUI.choose(choice: string)
	if not choosing or MatchClock.paused() then
		return
	end
	selected = choice
	refreshCards()
	ChooseRemote:FireServer(choice)
end

local function onChoose(beat: number)
	TrendUI.stop()
	roundToken += 1
	local token = roundToken
	selected = nil
	choosing = true
	refreshCards()
	showCards(true)

	-- Timer drains green -> yellow -> red, blended in Oklab so it never goes muddy brown.
	local total = beat * 4
	local t0 = MatchClock.now()
	task.spawn(function()
		while roundToken == token do
			local alpha = math.clamp((MatchClock.now() - t0) / total, 0, 1)
			ui.TimerFill.Size = UDim2.new(1 - alpha, -8 * (1 - alpha), 1, -8)
			ui.TimerFill.BackgroundColor3 = if alpha < 0.5
				then Oklab.lerp(Style.Colors.Win, Style.Colors.Gold, alpha * 2)
				else Oklab.lerp(Style.Colors.Gold, Style.Colors.Lose, (alpha - 0.5) * 2)
			if alpha >= 1 then
				break
			end
			task.wait()
		end
	end)

	for i, word in { "ROCK...", "PAPER...", "SCISSORS...", "SHOOT!" } do
		if roundToken ~= token then
			return
		end
		popWord(word, WORD_COLORS[i])
		MatchClock.wait(beat)
	end
	if roundToken == token then
		choosing = false
		showCards(false)
	end
end

local function onReveal(data)
	TrendUI.stop()
	choosing = false
	showCards(false)
	hideWord()

	local outcome = data.outcome
	-- shown = { Text, Color } from Trends.display; Color names a Style.Colors entry.
	local function fill(card, shown, who: string, fromX: number, toX: number)
		card.Chunky.SetColor(Style.Colors[shown.Color] or Style.Colors.Card)
		card.Icon.Text = shown.Text
		card.Who.Text = who
		card.Chunky.Holder.Position = UDim2.new(0.5, fromX, 0, 10)
		card.Chunky.Holder.Rotation = fromX / 20
		Motion.target(card.Chunky.Holder, 0.55, 3.2, { Position = UDim2.new(0.5, toX, 0, 10), Rotation = toX / 40 })
	end
	ui.Reveal.Visible = true
	fill(ui.Mine, data.mine, "YOU", -700, -110)
	fill(ui.Theirs, data.theirs, "THEM", 700, 110)

	if outcome == "win" then
		Sfx.play("Win")
	elseif outcome == "lose" then
		Sfx.play("Lose")
	end
	local color, title, sub
	if outcome == "win" then
		color, title, sub = Style.Colors.Win, "YOU WIN!", "Grab that pan!"
	elseif outcome == "lose" then
		color, title, sub = Style.Colors.Lose, "YOU LOSE", "Brace yourself!"
	else
		color, title, sub = Style.Colors.Tie, "TIE!", "Spin again!"
	end
	ui.Ribbon.SetColor(color)
	ui.RibbonTitle.Text = title
	ui.RibbonSub.Text = sub
	ui.RibbonScale.Scale = 0
	ui.Ribbon.Holder.Rotation = math.random(-6, 6)
	task.delay(0.22, function()
		Motion.target(ui.RibbonScale, 0.45, 4, { Scale = 1 })
	end)

	local token = roundToken
	task.delay(Config.RevealSeconds - 0.1, function()
		if roundToken ~= token then
			return
		end
		Motion.target(ui.Mine.Chunky.Holder, 0.9, 3, { Position = UDim2.new(0.5, -700, 0, 10) })
		Motion.target(ui.Theirs.Chunky.Holder, 0.9, 3, { Position = UDim2.new(0.5, 700, 0, 10) })
		Motion.target(ui.RibbonScale, 1, 5, { Scale = 0 })
		task.delay(0.35, function()
			if roundToken == token then
				ui.Reveal.Visible = false
			end
		end)
	end)
end

local function showRole(role: string)
	if role == "attacker" then
		ui.Role.SetColor(Style.Colors.Win)
		ui.RoleText.Text = "SMACK 'EM!"
	else
		ui.Role.SetColor(Style.Colors.Lose)
		ui.RoleText.Text = "BRACE YOURSELF..."
	end
	Motion.target(ui.Role.Holder, 0.55, 3, { Position = UDim2.new(0.5, 0, 1, -30) })
	task.delay(Config.TurnSeconds + Config.WindupSeconds + Config.SwingSeconds + 0.5, function()
		Motion.target(ui.Role.Holder, 0.9, 3, { Position = UDim2.new(0.5, 0, 1, 120) })
	end)
end

local function flashVignette()
	ui.Vignette.Visible = true
	for _, edge in ui.Vignette:GetChildren() do
		edge.BackgroundTransparency = 0
		Motion.target(edge, 1, 1.4, { BackgroundTransparency = 1 })
	end
	task.delay(1.2, function()
		ui.Vignette.Visible = false
	end)
end

local function confetti()
	ui.Confetti:ClearAllChildren()
	local colors = { Style.Colors.Rock, Style.Colors.Paper, Style.Colors.Scissors, Style.Colors.Win, Style.Colors.VS }
	local pieces = {}
	for i = 1, 70 do
		local piece = new("Frame", {
			Size = UDim2.fromOffset(math.random(10, 18), math.random(6, 12)),
			Position = UDim2.new(math.random(), 0, 0, -30),
			BackgroundColor3 = colors[(i % #colors) + 1],
			BorderSizePixel = 0,
			ZIndex = 26,
			Parent = ui.Confetti,
		}, { Style.corner(3) })
		pieces[i] = { Frame = piece, VX = (math.random() - 0.5) * 0.25, VY = math.random() * 0.3 + 0.15, Spin = math.random(-400, 400), Delay = math.random() * 0.5 }
	end
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function(dt)
		local t = os.clock() - t0
		if t > 4 or not ui.End.Visible then
			conn:Disconnect()
			ui.Confetti:ClearAllChildren()
			return
		end
		for _, p in pieces do
			if t > p.Delay then
				p.VY += dt * 0.35
				local pos = p.Frame.Position
				p.Frame.Position = UDim2.new(pos.X.Scale + p.VX * dt, 0, pos.Y.Scale + p.VY * dt, pos.Y.Offset)
				p.Frame.Rotation += p.Spin * dt
			end
		end
	end)
end

local function showEnd(won: boolean, winner: string)
	ui.End.Visible = true
	ui.End.BackgroundTransparency = 1
	Motion.target(ui.End, 1, 2, { BackgroundTransparency = 0.45 })
	for _, square in ui.EndBurst:GetChildren() do
		if square:IsA("Frame") then
			square.BackgroundColor3 = if won then Style.Colors.Gold else Style.Colors.Lose
		end
	end
	ui.EndBurstScale.Scale = 0
	Motion.target(ui.EndBurstScale, 0.5, 2.5, { Scale = 1 })
	ui.EndTitle.Text = if won then "VICTORY!" else "DEFEAT"
	ui.EndTitle.TextColor3 = if won then Style.White else Style.White
	ui.EndSub.Text = if won then "You panned 'em good!" else `{winner} wins this one`
	ui.EndTitleScale.Scale = 2.2
	Motion.target(ui.EndTitleScale, 0.4, 3.5, { Scale = 1 })
	if won then
		confetti()
	end
	task.delay(Config.MatchEndSeconds, function()
		Motion.target(ui.End, 1, 3, { BackgroundTransparency = 1 })
		Motion.target(ui.EndBurstScale, 1, 4, { Scale = 0 })
		Motion.target(ui.EndTitleScale, 1, 4, { Scale = 0 })
		task.delay(0.4, function()
			ui.End.Visible = false
		end)
	end)
end

-- Your own station's world scoreboard would sit right behind the HUD, so hide it locally while you play.
local hiddenBoard: BillboardGui? = nil
local function hideOwnBoard(hide: boolean)
	if hiddenBoard then
		hiddenBoard.Enabled = true
		hiddenBoard = nil
	end
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	local station: Instance? = seat
	while station and not (station.Parent and station.Parent.Name == "Stations") do
		station = station.Parent
	end
	local board = station and station:FindFirstChild("Scoreboard", true)
	if hide and board and board:IsA("BillboardGui") then
		board.Enabled = false
		hiddenBoard = board
	end
end

local function leaveMatch()
	hidePause()
	TrendUI.stop()
	hideOwnBoard(false)
	inMatch = false
	roundToken += 1
	choosing = false
	showCards(false)
	hideWord()
	showVersus(false)
	ui.Reveal.Visible = false
end

------------------------------------------------------------------------------------------------
-- Wiring
------------------------------------------------------------------------------------------------
function MatchUI.start()
	build()

	MatchRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Waiting" then
			showWaiting(data.seconds)
		elseif kind == "Start" then
			inMatch = true
			roundToken += 1
			hideWaiting()
			hitsToWin = data.hitsToWin
			ui.Left.Name.Text = localPlayer.DisplayName
			ui.Right.Name.Text = data.opponent
			headshot(ui.Left.Image, ui.Left.Emoji, localPlayer.UserId)
			headshot(ui.Right.Image, ui.Right.Emoji, data.opponentUserId)
			buildPips(ui.Left, hitsToWin)
			buildPips(ui.Right, hitsToWin)
			ui.FirstTo.Text = `First to {hitsToWin} hits`
			showVersus(true)
			hideOwnBoard(true)
			ui.Hint.Visible = true
			popWord(`VS {string.upper(data.opponent)}!`, Style.Colors.VS)
			local token = roundToken
			task.delay(1.4, function()
				if roundToken == token then
					hideWord()
				end
			end)
		elseif kind == "Spin" then
			hideWord()
			TrendUI.spin(data.trend, data.seconds)
			Sfx.play("Spin")
		elseif kind == "Play" then
			TrendUI.play(data.trend, data.data, data.seconds, function(score)
				ChooseRemote:FireServer(score)
			end)
		elseif kind == "Final" then
			-- Match point cutscene (client/FinalCutscene): a big word while the victory sting plays.
			popWord(if data.won then "PERFECT VICTORY!" else "UH OH...", if data.won then Style.Colors.Gold else Style.Colors.Lose)
			local token = roundToken
			task.delay(1.6, function()
				if roundToken == token then
					hideWord()
				end
			end)
		elseif kind == "Chip" and data.phase == "hide" then
			TrendUI.stop() -- Poison Chip plays on the table (client/PoisonChip), not in a panel
		elseif kind == "Choose" then
			task.spawn(onChoose, data.beat)
		elseif kind == "Reveal" then
			onReveal(data)
		elseif kind == "Hit" then
			showRole(data.role)
		elseif kind == "Score" then
			setPips(ui.Left, data.me)
			setPips(ui.Right, data.them)
		elseif kind == "End" then
			leaveMatch()
			showEnd(data.won, data.winner)
		elseif kind == "Abort" then
			leaveMatch()
			toast("Match cancelled")
		elseif kind == "Pause" then
			showPause(data.name, data.seconds, data.mine)
		elseif kind == "Resume" then
			hidePause()
		end
	end)

	MatchFx.Impact.Event:Connect(function(victim)
		if victim == localPlayer.Character then
			flashVignette()
		end
	end)

	-- Hide waiting/hint when you stand up.
	local function watchCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid") :: Humanoid
		humanoid.Seated:Connect(function(active)
			if not active then
				hideWaiting()
				ui.Hint.Visible = false
			end
		end)
	end
	if localPlayer.Character then
		task.spawn(watchCharacter, localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(watchCharacter)

	local keys = {
		[Enum.KeyCode.One] = "Rock",
		[Enum.KeyCode.Two] = "Paper",
		[Enum.KeyCode.Three] = "Scissors",
	}
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		local choice = keys[input.KeyCode]
		if choice then
			MatchUI.choose(choice)
		end
	end)
end

return MatchUI
