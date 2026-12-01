-- Trend roulette reel and the trend minigames, in the HUD's chunky style with a TikTok-ish cyan/pink
-- glitch accent. MatchUI drives it:
--   TrendUI.mount(parent)
--   TrendUI.spin(trendId, seconds)               reel scrolls through trends and lands on trendId
--   TrendUI.play(trendId, data, seconds, submit) runs the minigame; calls submit(score) exactly once
--   TrendUI.stop()                               slides away whatever is showing
-- RPS is not here: MatchUI keeps its own Rock/Paper/Scissors cards.
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Trends = require(Shared.Trends)
local Oklab = require(Shared.Oklab)
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)

local new, text = Style.new, Style.text

local TrendUI = {}

local CYAN = Color3.fromRGB(37, 244, 238)
local PINK = Color3.fromRGB(254, 44, 85)
local INK = Color3.fromRGB(22, 22, 32)
local PANEL = Color3.fromRGB(44, 44, 62)
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local mountPoint: Frame
local session = 0 -- bumped by every spin/play/stop; stale loops compare and bail
local cleanups: { () -> () } = {}

local function own(fn: () -> ())
	table.insert(cleanups, fn)
end

local function clear()
	session += 1
	local list = cleanups
	cleanups = {}
	for _, fn in list do
		fn()
	end
end

------------------------------------------------------------------------------------------------
-- Pieces
------------------------------------------------------------------------------------------------

-- Title with cyan and pink copies offset behind it.
local function glitchTitle(
	props: { Size: UDim2, Position: UDim2, AnchorPoint: Vector2?, Parent: Instance }
): (string) -> ()
	local holder = new("Frame", {
		Size = props.Size,
		Position = props.Position,
		AnchorPoint = props.AnchorPoint or Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Parent = props.Parent,
	})
	local labels = {}
	for i, spec in { { CYAN, -3, -2 }, { PINK, 3, 2 }, { Style.White, 0, 0 } } do
		local label = new("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			Position = UDim2.fromOffset(spec[2], spec[3]),
			BackgroundTransparency = 1,
			FontFace = Style.Title,
			TextScaled = true,
			TextColor3 = spec[1],
			Text = "",
			ZIndex = i + 1,
			Parent = holder,
		})
		if i == 3 then
			Style.stroke(3, INK).Parent = label
		end
		labels[i] = label
	end
	return function(value: string)
		for _, label in labels do
			label.Text = value
		end
	end
end

-- Dark chunky panel that springs up from below; removed on the next clear().
local function panel(size: Vector2, y: number)
	local chunky = Style.chunky({
		Name = "TrendPanel",
		Color = PANEL,
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.new(0.5, 0, 1, size.Y + 40),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Depth = 8,
		Radius = 26,
		Parent = mountPoint,
	})
	Motion.target(chunky.Holder, 0.62, 2.8, { Position = UDim2.new(0.5, 0, y, 0) })
	own(function()
		Motion.target(chunky.Holder, 0.9, 3, { Position = UDim2.new(0.5, 0, 1, size.Y + 40) })
		task.delay(0.45, function()
			chunky.Holder:Destroy()
		end)
	end)
	return chunky
end

local function timerBar(parent: Instance, y: number): (number) -> ()
	local track = new("Frame", {
		Size = UDim2.new(1, -48, 0, 14),
		Position = UDim2.new(0.5, 0, 0, y),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = INK,
		Parent = parent,
	}, { Style.corner(7) })
	local fill = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = CYAN,
		BorderSizePixel = 0,
		Parent = track,
	}, { Style.corner(7) })
	return function(alpha: number)
		fill.Size = UDim2.fromScale(1 - alpha, 1)
		fill.BackgroundColor3 = Oklab.lerp(CYAN, PINK, alpha)
	end
end

local function pop(target: Instance, from: number, damping: number?, freq: number?)
	Motion.set(target, { Scale = from })
	Motion.target(target, damping or 0.4, freq or 5, { Scale = 1 })
end

-- Chunky button that reacts on press (not release) so mashing feels instant.
local function bigButton(
	parent: Instance,
	props: { Text: string, Color: Color3, Size: UDim2, Position: UDim2, Key: string? },
	onPress: () -> ()
)
	local chunky = Style.chunky({
		Color = props.Color,
		Size = props.Size,
		Position = props.Position,
		AnchorPoint = Vector2.new(0.5, 0),
		Depth = 8,
		Radius = 22,
		Parent = parent,
	})
	local label = text({
		Size = UDim2.new(1, -20, 1, -18),
		Position = UDim2.fromOffset(10, 5),
		Text = props.Text,
		Parent = chunky.Face,
	}, 3)
	if props.Key and not isTouch then
		new("Frame", {
			Size = UDim2.fromOffset(30, 30),
			Position = UDim2.fromOffset(-8, -8),
			BackgroundColor3 = Style.Navy,
			ZIndex = 3,
			Parent = chunky.Face,
		}, {
			Style.corner(),
			Style.stroke(3, Style.White, true),
			text(
				{
					Size = UDim2.fromScale(0.7, 0.7),
					Position = UDim2.fromScale(0.5, 0.52),
					AnchorPoint = Vector2.new(0.5, 0.5),
					Text = props.Key,
					ZIndex = 4,
				},
				0
			),
		})
	end
	local scale = new("UIScale", { Parent = chunky.Holder })
	local hit = new("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 10,
		Parent = chunky.Holder,
	})
	local function press()
		Motion.set(chunky.Face, { Position = UDim2.fromOffset(0, chunky.Depth * 0.8) })
		Motion.target(chunky.Face, 0.45, 6, { Position = UDim2.fromOffset(0, 0) })
		pop(scale, 0.93, 0.45, 6)
		onPress()
	end
	hit.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			press()
		end
	end)
	return { Chunky = chunky, Label = label, Press = press }
end

-- Binds keys above the camera/movement controls and sinks them for the length of the game.
local actionCount = 0
local function bindKeys(keys: { Enum.KeyCode }, onKey: (Enum.KeyCode) -> ())
	actionCount += 1
	local name = "TrendUI" .. actionCount
	ContextActionService:BindActionAtPriority(name, function(_, state, input)
		if state == Enum.UserInputState.Begin then
			onKey(input.KeyCode)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 10, table.unpack(keys))
	own(function()
		ContextActionService:UnbindAction(name)
	end)
end

local function every(fn: (number) -> ())
	local conn = RunService.RenderStepped:Connect(fn)
	own(function()
		conn:Disconnect()
	end)
end

-- Small emoji that drifts up and fades.
local function floater(parent: Instance, emoji: string, x: number, y: number)
	local label = text({
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.fromOffset(x, y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Text = emoji,
		Rotation = math.random(-25, 25),
		ZIndex = 8,
		Parent = parent,
	}, 0)
	Motion.target(
		label,
		0.9,
		1.6,
		{ Position = UDim2.fromOffset(x + math.random(-40, 40), y - 90), TextTransparency = 1 }
	)
	task.delay(0.8, function()
		label:Destroy()
	end)
end

------------------------------------------------------------------------------------------------
-- Roulette
------------------------------------------------------------------------------------------------
local CARD_W, CARD_GAP = 118, 12
local STEP = CARD_W + CARD_GAP
local REEL_CARDS = 36
local LAND_INDEX = 30

local function reelCard(parent: Instance, trend: Trends.Trend, index: number)
	local holder = new("Frame", {
		Size = UDim2.fromOffset(CARD_W, 112),
		Position = UDim2.fromOffset((index - 1) * STEP, 4),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	local scale = new("UIScale", { Parent = holder })
	local chunky =
		Style.chunky({ Color = trend.Color, Size = UDim2.fromScale(1, 1), Depth = 7, Radius = 20, Parent = holder })
	text(
		{
			Size = UDim2.fromScale(0.62, 0.52),
			Position = UDim2.fromScale(0.5, 0.06),
			AnchorPoint = Vector2.new(0.5, 0),
			Text = trend.Emoji,
			Parent = chunky.Face,
		},
		0
	)
	text({
		Size = UDim2.new(0.9, 0, 0.3, 0),
		Position = UDim2.fromScale(0.5, 0.62),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = string.upper(trend.Name),
		Parent = chunky.Face,
	}, 2)
	return { Holder = holder, Scale = scale }
end

function TrendUI.spin(id: string, seconds: number)
	clear()
	local token = session
	local target = Trends.get(id)
	local p = panel(Vector2.new(640, 300), 0.5)
	local face = p.Face

	glitchTitle({ Size = UDim2.new(1, -40, 0, 42), Position = UDim2.new(0.5, 0, 0, 10), Parent = face })(
		"TIKTOK TREND ROULETTE"
	)

	local window = new("Frame", {
		Size = UDim2.new(1, -36, 0, 128),
		Position = UDim2.new(0.5, 0, 0, 62),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = INK,
		ClipsDescendants = true,
		Parent = face,
	}, { Style.corner(18) })
	local strip =
		new("Frame", { Size = UDim2.fromOffset(REEL_CARDS * STEP, 128), BackgroundTransparency = 1, Parent = window })

	-- Shuffled cycle of every trend, with the target sitting at LAND_INDEX.
	local order = table.clone(Trends.List)
	local cards = {}
	for i = 1, REEL_CARDS do
		if (i - 1) % #order == 0 then
			for j = #order, 2, -1 do
				local k = math.random(1, j)
				order[j], order[k] = order[k], order[j]
			end
		end
		local trend = if i == LAND_INDEX then target else order[((i - 1) % #order) + 1]
		cards[i] = reelCard(strip, trend, i)
	end

	-- Centre marker: cyan frame with a pink notch on top.
	local windowWidth = 640 - 36
	local marker = new("Frame", {
		Size = UDim2.fromOffset(CARD_W + 12, 124),
		Position = UDim2.new(0.5, 0, 0, 64),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		ZIndex = 6,
		Parent = face,
	}, { Style.corner(22), Style.stroke(5, CYAN, true) })
	local markerScale = new("UIScale", { Parent = marker })
	new("Frame", {
		Size = UDim2.fromOffset(22, 22),
		Position = UDim2.new(0.5, 0, 0, -6),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = PINK,
		BorderSizePixel = 0,
		ZIndex = 7,
		Parent = marker,
	}, { Style.stroke(3, INK, true) })

	local setName =
		glitchTitle({ Size = UDim2.new(1, -60, 0, 44), Position = UDim2.new(0.5, 0, 0, 200), Parent = face })
	local hint = text({
		Size = UDim2.new(1, -60, 0, 24),
		Position = UDim2.new(0.5, 0, 0, 248),
		AnchorPoint = Vector2.new(0.5, 0),
		FontFace = Style.Body,
		Text = "",
		Parent = face,
	}, 2)
	setName("SPINNING...")

	-- Ease-out scroll so the card under the marker ends on the target, with a tick pop per card.
	local spinTime = math.max(seconds - 1, 1)
	local startX = -STEP * 2
	local endX = windowWidth / 2 - ((LAND_INDEX - 1) * STEP + CARD_W / 2)
	local t0 = os.clock()
	local lastCard = -1
	local landed = false
	every(function()
		if session ~= token or landed then
			return
		end
		local alpha = math.clamp((os.clock() - t0) / spinTime, 0, 1)
		local eased = 1 - (1 - alpha) ^ 4
		local x = startX + (endX - startX) * eased
		strip.Position = UDim2.fromOffset(x, 0)
		local under = math.floor((windowWidth / 2 - x) / STEP)
		if under ~= lastCard then
			lastCard = under
			pop(markerScale, 1.08, 0.5, 7)
		end
		if alpha >= 1 then
			landed = true
			pop(cards[LAND_INDEX].Scale, 1.35, 0.35, 4)
			setName(string.upper(target.Name) .. "!")
			hint.Text = target.Hint
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Minigames. Each gets ctx and returns the score to send if time runs out first.
------------------------------------------------------------------------------------------------
type Ctx = {
	Body: Frame,
	Data: { [string]: any },
	Seconds: number,
	Start: number,
	Send: (any) -> (),
	Sent: () -> boolean,
	Status: (string, Color3?) -> (),
}

local GAMES: { [string]: (Ctx) -> () -> any } = {}

GAMES.BottleFlip = function(ctx)
	local body = ctx.Body
	local meter = new("Frame", {
		Size = UDim2.new(0, 460, 0, 46),
		Position = UDim2.new(0.5, 0, 0, 74),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Style.Colors.Lose,
		Parent = body,
	}, { Style.corner(14), Style.stroke(3, INK, true) })
	new("Frame", {
		Size = UDim2.fromScale(Trends.GOOD, 1),
		Position = UDim2.fromScale(0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Style.Colors.Gold,
		BorderSizePixel = 0,
		Parent = meter,
	})
	new("Frame", {
		Size = UDim2.fromScale(Trends.LAND, 1),
		Position = UDim2.fromScale(0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Style.Colors.Win,
		BorderSizePixel = 0,
		Parent = meter,
	})
	local needle = new("Frame", {
		Size = UDim2.new(0, 8, 1, 22),
		Position = UDim2.fromScale(0, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Style.White,
		ZIndex = 3,
		Parent = meter,
	}, { Style.corner(4), Style.stroke(3, INK, true) })
	local bottle = text({
		Size = UDim2.fromOffset(64, 64),
		Position = UDim2.new(0.5, 0, 0, 6),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = "🍾",
		Parent = body,
	}, 0)

	local stopped = false
	local p = 0
	every(function()
		if stopped then
			return
		end
		local phase = ((os.clock() - ctx.Start) * ctx.Data.speed) % 1
		p = 1 - math.abs(2 * phase - 1) -- 0 -> 1 -> 0 at a steady speed
		needle.Position = UDim2.fromScale(p, 0.5)
	end)

	local function flip()
		if stopped or ctx.Sent() then
			return
		end
		stopped = true
		local miss = math.abs(p - 0.5) * 2
		ctx.Send(miss)
		local landedIt = miss <= Trends.LAND
		-- Bottle tumbles, then lands upright or falls over.
		Motion.set(bottle, { Rotation = 0 })
		Motion.target(bottle, 0.7, 2.2, { Rotation = if landedIt then 720 else 630 })
		task.delay(0.55, function()
			if landedIt then
				ctx.Status("LANDED IT! 🎯", Style.Colors.Win)
			elseif miss <= Trends.GOOD then
				ctx.Status(`So close! {Trends.format("BottleFlip", miss)}`, Style.Colors.Gold)
			else
				ctx.Status(`FLOP! {Trends.format("BottleFlip", miss)}`, Style.Colors.Lose)
			end
		end)
	end

	bigButton(
		body,
		{
			Text = "FLIP!",
			Color = Style.Colors.Win,
			Size = UDim2.fromOffset(220, 74),
			Position = UDim2.new(0.5, 0, 0, 142),
			Key = "E",
		},
		flip
	)
	bindKeys({ Enum.KeyCode.E, Enum.KeyCode.F, Enum.KeyCode.ButtonX }, flip)
	return function()
		return 1
	end
end

GAMES.Dance = function(ctx)
	local body = ctx.Body
	local sequence: { string } = ctx.Data.sequence
	local ARROW = { Left = "⬅️", Up = "⬆️", Right = "➡️", Down = "⬇️" }

	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, 70),
		Position = UDim2.fromOffset(0, 8),
		BackgroundTransparency = 1,
		Parent = body,
	}, {
		new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local tiles = {}
	for i, dir in sequence do
		local slot =
			new("Frame", { LayoutOrder = i, Size = UDim2.fromOffset(62, 62), BackgroundTransparency = 1, Parent = row })
		local tile = new("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Style.White,
			Parent = slot,
		}, { Style.corner(16), Style.stroke(3, INK, true) })
		local stroke = tile:FindFirstChildOfClass("UIStroke") :: UIStroke
		text(
			{
				Size = UDim2.fromScale(0.72, 0.72),
				Position = UDim2.fromScale(0.5, 0.5),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Text = ARROW[dir],
				Parent = tile,
			},
			0
		)
		tiles[i] = { Tile = tile, Stroke = stroke, Scale = new("UIScale", { Parent = slot }) }
	end

	local index = 1
	local penalty = 0
	local function highlight()
		for i, t in tiles do
			if i == index then
				t.Stroke.Color = CYAN
				t.Stroke.Thickness = 5
				Motion.target(t.Scale, 0.5, 5, { Scale = 1.14 })
			elseif i > index then
				t.Stroke.Color = INK
				t.Stroke.Thickness = 3
				Motion.target(t.Scale, 0.5, 5, { Scale = 1 })
			end
		end
	end
	highlight()

	local function input(dir: string)
		if index > #sequence or ctx.Sent() then
			return
		end
		local t = tiles[index]
		if dir == sequence[index] then
			t.Tile.BackgroundColor3 = Style.Colors.Win
			t.Stroke.Color = INK
			t.Stroke.Thickness = 3
			pop(t.Scale, 1.35, 0.4, 6)
			floater(body, "✨", 60 + index * 72, 30)
			index += 1
			if index > #sequence then
				local time = os.clock() - ctx.Start + penalty
				ctx.Send(time)
				ctx.Status(`NAILED IT! {string.format("%.2fs", time)}`, Style.Colors.Win)
			else
				highlight()
			end
		else
			penalty += Trends.DANCE_PENALTY
			t.Tile.BackgroundColor3 = Style.Colors.Lose
			Motion.set(t.Tile, { Position = UDim2.fromOffset(10, 0) })
			Motion.target(t.Tile, 0.2, 9, { Position = UDim2.fromOffset(0, 0) })
			task.delay(0.25, function()
				if index <= #sequence and tiles[index] == t then
					t.Tile.BackgroundColor3 = Style.White
				end
			end)
			ctx.Status(`Wrong move! +{Trends.DANCE_PENALTY}s`, Style.Colors.Lose)
		end
	end

	local pad = new("Frame", {
		Size = UDim2.new(1, 0, 0, 84),
		Position = UDim2.fromOffset(0, 104),
		BackgroundTransparency = 1,
		Parent = body,
	})
	for i, dir in Trends.ARROWS do
		bigButton(pad, {
			Text = ARROW[dir],
			Color = if i % 2 == 0 then PINK else CYAN,
			Size = UDim2.fromOffset(92, 80),
			Position = UDim2.new(0.5, (i - 2.5) * 108, 0, 0),
		}, function()
			input(dir)
		end)
	end
	local keyToDir = {
		[Enum.KeyCode.Left] = "Left",
		[Enum.KeyCode.A] = "Left",
		[Enum.KeyCode.Up] = "Up",
		[Enum.KeyCode.W] = "Up",
		[Enum.KeyCode.Right] = "Right",
		[Enum.KeyCode.D] = "Right",
		[Enum.KeyCode.Down] = "Down",
		[Enum.KeyCode.S] = "Down",
		[Enum.KeyCode.DPadLeft] = "Left",
		[Enum.KeyCode.DPadUp] = "Up",
		[Enum.KeyCode.DPadRight] = "Right",
		[Enum.KeyCode.DPadDown] = "Down",
	}
	local keys = {}
	for key in keyToDir do
		table.insert(keys, key)
	end
	bindKeys(keys, function(key)
		input(keyToDir[key])
	end)
	if not isTouch then
		ctx.Status("Arrow keys or WASD", Style.White)
	end
	return function()
		return Trends.DANCE_SECONDS + (#sequence - index + 1)
	end
end

GAMES.BeatDrop = function(ctx)
	local body = ctx.Body
	local drop: number = ctx.Data.drop
	local bars = {}
	local eq = new("Frame", {
		Size = UDim2.fromOffset(300, 90),
		Position = UDim2.new(0.5, 0, 0, 8),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Parent = body,
	})
	for i = 1, 9 do
		bars[i] = new("Frame", {
			Size = UDim2.new(0, 22, 0.3, 0),
			Position = UDim2.new(0, (i - 1) * 34 + 2, 1, 0),
			AnchorPoint = Vector2.new(0, 1),
			BackgroundColor3 = if i % 2 == 0 then PINK else CYAN,
			Parent = eq,
		}, { Style.corner(6), Style.stroke(2, INK, true) })
	end

	local button
	local dropped = false
	local tapped = false
	ctx.Status("Wait for it...", Style.White)
	every(function()
		local t = os.clock() - ctx.Start
		if not dropped and t >= drop then
			dropped = true
			button.Chunky.SetColor(Style.Colors.Win)
			button.Label.Text = "TAP!"
			if not tapped then
				ctx.Status("DROP! TAP NOW!", Style.Colors.Gold)
			end
		end
		for i, bar in bars do
			local h
			if dropped then
				h = 0.75 + 0.25 * math.abs(math.sin(t * 22 + i))
				bar.BackgroundColor3 = if math.floor(t * 12 + i) % 2 == 0 then Style.Colors.Gold else PINK
			else
				-- The build-up gets busier as the drop gets closer.
				local energy = 0.2 + 0.5 * math.clamp(t / drop, 0, 1)
				h = 0.15 + energy * math.abs(math.sin(t * (5 + i * 0.7) + i * 1.3))
			end
			bar.Size = UDim2.new(0, 22, h, 0)
		end
	end)

	local function tap()
		if tapped or ctx.Sent() then
			return
		end
		tapped = true
		local t = os.clock() - ctx.Start
		if t < drop then
			ctx.Send(Trends.FALSE_START)
			ctx.Status("TOO EARLY! 😬", Style.Colors.Lose)
		else
			local reaction = t - drop
			ctx.Send(reaction)
			ctx.Status(`{math.floor(reaction * 1000 + 0.5)}ms! ⚡`, Style.Colors.Win)
		end
	end
	button = bigButton(
		body,
		{
			Text = "WAIT...",
			Color = Color3.fromRGB(130, 132, 150),
			Size = UDim2.fromOffset(240, 78),
			Position = UDim2.new(0.5, 0, 0, 112),
			Key = "E",
		},
		tap
	)
	bindKeys({ Enum.KeyCode.E, Enum.KeyCode.F, Enum.KeyCode.ButtonX }, tap)
	return function()
		return Trends.NO_TAP
	end
end

GAMES.Clap = function(ctx)
	local body = ctx.Body
	local count = 0
	local counter = text({
		Size = UDim2.fromOffset(200, 70),
		Position = UDim2.new(0.5, 0, 0, 6),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = "0",
		Parent = body,
	}, 4)
	local counterScale = new("UIScale", { Parent = counter })
	local function clap()
		if ctx.Sent() or os.clock() - ctx.Start > ctx.Seconds then
			return
		end
		count += 1
		counter.Text = tostring(count)
		pop(counterScale, 1.25, 0.45, 7)
		floater(body, "👏", 270 + math.random(-120, 120), 150)
	end
	bigButton(
		body,
		{
			Text = "👏 CLAP!",
			Color = Style.Colors.Gold,
			Size = UDim2.fromOffset(260, 96),
			Position = UDim2.new(0.5, 0, 0, 92),
			Key = "E",
		},
		clap
	)
	bindKeys({ Enum.KeyCode.E, Enum.KeyCode.F, Enum.KeyCode.ButtonX }, clap)
	ctx.Status(if isTouch then "Tap tap tap!" else "Click or mash E / F!", Style.White)
	return function()
		return count
	end
end

------------------------------------------------------------------------------------------------
-- API
------------------------------------------------------------------------------------------------
function TrendUI.mount(parent: Frame)
	mountPoint = parent
end

function TrendUI.play(id: string, data: { [string]: any }, seconds: number, submit: (any) -> ())
	clear()
	local game_ = GAMES[id]
	if not game_ then
		return
	end
	local token = session
	local trend = Trends.get(id)
	local p = panel(Vector2.new(580, 360), 0.6)
	local face = p.Face

	glitchTitle({ Size = UDim2.new(1, -40, 0, 40), Position = UDim2.new(0.5, 0, 0, 10), Parent = face })(
		`{trend.Emoji} {string.upper(trend.Name)}`
	)
	local setTimer = timerBar(face, 56)
	local body = new("Frame", {
		Size = UDim2.new(1, -40, 0, 220),
		Position = UDim2.fromOffset(20, 78),
		BackgroundTransparency = 1,
		Parent = face,
	})
	local status = text({
		Size = UDim2.new(1, -40, 0, 26),
		Position = UDim2.new(0.5, 0, 1, -36),
		AnchorPoint = Vector2.new(0.5, 0),
		FontFace = Style.Body,
		Text = trend.Hint,
		Parent = face,
	}, 2)
	local statusScale = new("UIScale", { Parent = status })

	local sent = false
	local ctx: Ctx = {
		Body = body,
		Data = data,
		Seconds = seconds,
		Start = os.clock(),
		Send = function(score)
			if sent or session ~= token then
				return
			end
			sent = true
			submit(score)
		end,
		Sent = function()
			return sent
		end,
		Status = function(message: string, color: Color3?)
			status.Text = message
			status.TextColor3 = color or Style.White
			pop(statusScale, 1.2, 0.45, 6)
		end,
	}
	local onTimeout = game_(ctx)
	every(function()
		local alpha = math.clamp((os.clock() - ctx.Start) / seconds, 0, 1)
		setTimer(alpha)
		if alpha >= 1 and not sent then
			ctx.Send(onTimeout())
			ctx.Status("TIME'S UP!", Style.Colors.Lose)
		end
	end)
end

function TrendUI.stop()
	clear()
end

return TrendUI
