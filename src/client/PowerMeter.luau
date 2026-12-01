-- Vertical "tap to stop" power meter, styled like a 2K shot meter in the game's chunky look.
-- A needle races up and down a glossy capsule split into four coloured zones
-- (WHIFF / HIT / HARD / LAUNCH). Tap (Space / click / touch / gamepad A) to lock it in.
--   PowerMeter.open(seconds, onStop)   attacker: show it and call onStop(power) once
--   PowerMeter.announce(tierId)        victim: big "incoming" word so they know what's coming
--   PowerMeter.close()
-- Style notes from the vault "Slop UI" research: tinted outlines (never pure black), extruded text,
-- stickers tilted a few degrees, bouncy Back-Out style pops, things always slightly moving.
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local HitPower = require(Shared.HitPower)
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)

local PowerMeter = {}

local new, text = Style.new, Style.text
local localPlayer = Players.LocalPlayer
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local TRACK_W, TRACK_H = 58, 380
local ui = {} :: { [string]: any }
local built = false
local session = 0
local stopped = true
local openedAt = 0
local onStopCallback: ((number) -> ())? = nil
local renderConn: RBXScriptConnection? = nil

-- Text with a 3 px "extruded" copy underneath in the outline colour.
local function extruded(props: { [string]: any }, outline: Color3, thickness: number?): (TextLabel, TextLabel)
	local holder = new("Frame", {
		Size = props.Size,
		Position = props.Position,
		AnchorPoint = props.AnchorPoint or Vector2.zero,
		Rotation = props.Rotation or 0,
		BackgroundTransparency = 1,
		ZIndex = props.ZIndex or 1,
		Parent = props.Parent,
	})
	local shadow = text({
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(0, 3),
		Text = props.Text,
		TextColor3 = outline,
		ZIndex = (props.ZIndex or 1),
		Parent = holder,
	}, thickness or 3)
	;(shadow:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = outline
	local label = text({
		Size = UDim2.fromScale(1, 1),
		Text = props.Text,
		TextColor3 = props.TextColor3 or Style.White,
		ZIndex = (props.ZIndex or 1) + 1,
		Parent = holder,
	}, thickness or 3)
	;(label:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = outline
	return label, shadow
end

local function setExtrudedText(label: TextLabel, shadow: TextLabel, value: string)
	label.Text = value
	shadow.Text = value
end

local function zoneBounds(index: number): (number, number)
	local tier = HitPower.Tiers[index]
	local above = HitPower.Tiers[index - 1]
	return tier.Min, if above then above.Min else 1
end

local function build()
	built = true
	local gui = new("ScreenGui", {
		Name = "PowerMeter",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 10,
		Enabled = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	ui.Gui = gui

	-- Full-screen white flash for a LAUNCH lock-in.
	ui.Flash = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 50,
		Parent = gui,
	})

	local holder = new("Frame", {
		Name = "Meter",
		Size = UDim2.fromOffset(110, TRACK_H + 40),
		Position = UDim2.new(1, -150, 0.5, 20),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	ui.Holder = holder
	ui.ScreenScale = new("UIScale", { Parent = holder })
	ui.PopScale = 1

	-- Chunky capsule body.
	local body = Style.chunky({
		Color = Color3.fromRGB(58, 62, 120),
		Size = UDim2.fromScale(1, 1),
		Depth = 10,
		Radius = 40,
		Parent = holder,
	})
	ui.Body = body

	-- Track (CanvasGroup so the rounded corners clip the zones and fill).
	local track = new("CanvasGroup", {
		Name = "Track",
		Size = UDim2.fromOffset(TRACK_W, TRACK_H),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(16, 18, 42),
		Parent = body.Face,
	}, { Style.corner(TRACK_W // 2) })
	new("UIStroke", {
		Thickness = 3,
		Color = Color3.fromRGB(12, 14, 34),
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = track,
	})

	-- Dim zone bands.
	ui.Zones = {}
	for i, tier in HitPower.Tiers do
		local lo, hi = zoneBounds(i)
		local band = new("Frame", {
			Name = tier.Id,
			Size = UDim2.fromScale(1, hi - lo),
			Position = UDim2.fromScale(0, 1 - hi),
			BackgroundColor3 = tier.Color,
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			Parent = track,
		}, {
			new("UIGradient", {
				Rotation = 0,
				Color = ColorSequence.new(Style.lighter(tier.Color, 0.25), Style.darker(tier.Color, 0.15)),
			}),
		})
		ui.Zones[tier.Id] = band
	end
	-- LAUNCH zone shimmer: a soft white band that sweeps upward forever.
	ui.Shimmer = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		BackgroundTransparency = 0,
		Parent = ui.Zones.Launch,
	})
	ui.ShimmerGradient = new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.42, 1),
			NumberSequenceKeypoint.new(0.5, 0.55),
			NumberSequenceKeypoint.new(0.58, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = ui.Shimmer,
	})

	-- Bright fill that rises with the needle.
	ui.Fill = new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(1, 0),
		Position = UDim2.fromScale(0, 1),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = track,
	})
	ui.FillGradient = new("UIGradient", { Rotation = 90, Parent = ui.Fill })
	new("Frame", {
		Name = "Gloss",
		Size = UDim2.new(0.3, 0, 1, 0),
		Position = UDim2.fromScale(0.14, 0),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.68,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = ui.Fill,
	})

	-- Tick lines between zones.
	for i = 1, #HitPower.Tiers - 1 do
		local y = HitPower.Tiers[i].Min
		new("Frame", {
			Size = UDim2.new(1, 0, 0, 3),
			Position = UDim2.fromScale(0, 1 - y),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = Color3.fromRGB(12, 14, 34),
			BorderSizePixel = 0,
			ZIndex = 4,
			Parent = track,
		})
	end

	-- Lane the same size as the track (not clipped) for the needle and the zone stickers.
	local lane = new("Frame", {
		Name = "Lane",
		Size = UDim2.fromOffset(TRACK_W, TRACK_H),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = body.Face,
	})
	ui.Lane = lane

	-- Zone stickers on the left, tilted like the top-chart games do.
	ui.Stickers = {}
	for i, tier in HitPower.Tiers do
		local lo, hi = zoneBounds(i)
		local outline = Style.darker(tier.Color, 0.72)
		local sticker = new("Frame", {
			Name = tier.Id,
			Size = UDim2.fromOffset(98, 32),
			Position = UDim2.new(0, -42, 1 - (lo + hi) / 2, 0),
			AnchorPoint = Vector2.new(1, 0.5),
			Rotation = -6,
			BackgroundColor3 = tier.Color,
			BorderSizePixel = 0,
			ZIndex = 6,
			Parent = lane,
		}, {
			Style.corner(10),
			Style.stroke(3, outline, true),
			new("UIGradient", {
				Rotation = 90,
				Color = ColorSequence.new(Style.lighter(tier.Color, 0.3), tier.Color),
			}),
		})
		extruded({
			Size = UDim2.new(1, -14, 1, -8),
			Position = UDim2.fromOffset(7, 3),
			Text = tier.Label,
			ZIndex = 7,
			Parent = sticker,
		}, outline, 2.4)
		local scale = new("UIScale", { Parent = sticker })
		ui.Stickers[tier.Id] = { Frame = sticker, Scale = scale }
	end

	-- Needle.
	local needle = new("Frame", {
		Name = "Needle",
		Size = UDim2.fromOffset(TRACK_W + 34, 16),
		Position = UDim2.fromScale(0.5, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 10,
		Parent = lane,
	})
	ui.Needle = needle
	ui.NeedleScale = new("UIScale", { Parent = needle })
	ui.NeedleGlow = new("Frame", {
		Size = UDim2.new(1, 16, 1, 16),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		ZIndex = 10,
		Parent = needle,
	}, { Style.corner() })
	new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 11,
		Parent = needle,
	}, { Style.corner(8), Style.stroke(3, Style.Navy, true) })
	-- Arrow pointing into the track from the right.
	new("Frame", {
		Size = UDim2.fromOffset(18, 18),
		Position = UDim2.new(1, 6, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 11,
		Parent = needle,
	}, { Style.corner(4), Style.stroke(3, Style.Navy, true) })

	-- "TAP!" title above, hint + timer below.
	ui.Title, ui.TitleShadow = extruded({
		Size = UDim2.fromOffset(170, 58),
		Position = UDim2.new(0.5, 0, 0, -8),
		AnchorPoint = Vector2.new(0.5, 1),
		Rotation = -4,
		Text = "TAP!",
		TextColor3 = Style.Colors.Gold,
		Parent = holder,
	}, Color3.fromRGB(70, 40, 0), 3.5)
	ui.TitleFrame = ui.Title.Parent
	ui.Hint = text({
		Size = UDim2.fromOffset(190, 26),
		Position = UDim2.new(0.5, 0, 1, 14),
		AnchorPoint = Vector2.new(0.5, 0),
		FontFace = Style.Body,
		Text = if isTouch then "TAP THE SCREEN" else "SPACE / CLICK",
		Parent = holder,
	}, 2.5)
	local timerTrack = new("Frame", {
		Size = UDim2.fromOffset(104, 12),
		Position = UDim2.new(0.5, 0, 1, 48),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Color3.fromRGB(16, 18, 42),
		BorderSizePixel = 0,
		Parent = holder,
	}, { Style.corner(), Style.stroke(2.5, Color3.fromRGB(12, 14, 34), true) })
	ui.Timer = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Style.White,
		BorderSizePixel = 0,
		Parent = timerTrack,
	}, { Style.corner() })

	-- Result word that pops out next to the needle.
	local result = new("Frame", {
		Name = "Result",
		Size = UDim2.fromOffset(280, 100),
		Position = UDim2.new(0, -150, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 20,
		Parent = holder,
	})
	ui.Result = result
	ui.ResultScale = new("UIScale", { Parent = result })
	ui.ResultBurst = Style.burst({
		Color = Style.Colors.Gold,
		Size = UDim2.fromOffset(150, 150),
		Position = UDim2.fromScale(0.5, 0.5),
		Points = 4,
		Parent = result,
	})
	ui.ResultText, ui.ResultShadow = extruded({
		Size = UDim2.fromScale(1, 0.62),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = -6,
		Text = "",
		ZIndex = 22,
		Parent = result,
	}, Style.Navy, 4)

	-- Victim's "incoming" banner (top centre).
	local incoming = new("Frame", {
		Name = "Incoming",
		Size = UDim2.fromOffset(420, 120),
		Position = UDim2.new(0.5, 0, 0.3, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	ui.Incoming = incoming
	ui.IncomingScale = new("UIScale", { Parent = incoming })
	ui.IncomingSmall = text({
		Size = UDim2.fromOffset(300, 34),
		Position = UDim2.fromScale(0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0),
		FontFace = Style.Body,
		Text = "INCOMING...",
		Parent = incoming,
	}, 3)
	ui.IncomingText, ui.IncomingShadow = extruded({
		Size = UDim2.new(1, 0, 0, 76),
		Position = UDim2.new(0.5, 0, 0, 38),
		AnchorPoint = Vector2.new(0.5, 0),
		Rotation = -4,
		Text = "",
		Parent = incoming,
	}, Style.Navy, 4)

	local function rescale()
		local camera = workspace.CurrentCamera
		local size = camera and camera.ViewportSize or Vector2.new(1050, 620)
		ui.ScreenScale.Scale = math.clamp(math.min(size.X / 1050, size.Y / 620), 0.55, 1.15)
		ui.IncomingScaleBase = ui.ScreenScale.Scale
	end
	rescale()
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
end

local function colorFor(tier: HitPower.Tier): ColorSequence
	return ColorSequence.new(Style.lighter(tier.Color, 0.35), tier.Color)
end

local function setNeedle(power: number)
	ui.Needle.Position = UDim2.fromScale(0.5, 1 - power)
	ui.Fill.Size = UDim2.fromScale(1, power)
	local tier = HitPower.tier(power)
	ui.FillGradient.Color = colorFor(tier)
	ui.NeedleGlow.BackgroundColor3 = tier.Color
	for id, sticker in ui.Stickers do
		local active = id == tier.Id
		Motion.target(sticker.Scale, 0.55, 6, { Scale = if active then 1.16 else 1 })
		Motion.target(sticker.Frame, 0.6, 5, { Rotation = if active then -9 else -6 })
	end
end

local function showResult(power: number)
	local tier = HitPower.tier(power)
	ui.Result.Visible = true
	ui.Result.Position = UDim2.new(0, -150, 1 - math.clamp(power, 0.12, 0.88), 0)
	ui.ResultScale.Scale = 0.2
	setExtrudedText(ui.ResultText, ui.ResultShadow, tier.Word)
	ui.ResultText.TextColor3 = tier.Color
	for _, square in ui.ResultBurst:GetChildren() do
		if square:IsA("Frame") then
			square.BackgroundColor3 = if tier.Id == "Bad" then Color3.fromRGB(70, 72, 96) else Style.Colors.Card
		end
	end
	ui.ResultBurst.Visible = tier.Id ~= "Bad"
	Motion.target(ui.ResultScale, 0.42, 4.5, { Scale = 1 })
	-- Needle punches, fill flashes white then settles to the tier colour.
	ui.NeedleScale.Scale = 1.45
	Motion.target(ui.NeedleScale, 0.4, 5, { Scale = 1 })
	ui.FillGradient.Color = ColorSequence.new(Color3.new(1, 1, 1))
	task.delay(0.08, function()
		ui.FillGradient.Color = colorFor(tier)
	end)
	if tier.Id == "Launch" then
		ui.Flash.BackgroundTransparency = 0.25
		Motion.target(ui.Flash, 1, 2.2, { BackgroundTransparency = 1 })
	end
	if tier.Id == "Bad" then
		-- Sad shake.
		task.spawn(function()
			for _, dx in { -8, 8, -5, 5, 0 } do
				ui.Holder.Position = UDim2.new(1, -150 + dx, 0.5, 20)
				task.wait(0.04)
			end
		end)
	end
end

-- While the meter is up, Space / gamepad A tap the meter instead of jumping out of the chair,
-- and the touch jump button is hidden for the same reason.
local function lockInput(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority("RPSMeterTap", function(_, state)
			if state == Enum.UserInputState.Begin then
				PowerMeter.tap()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	else
		ContextActionService:UnbindAction("RPSMeterTap")
	end
	pcall(function()
		GuiService.TouchControlsEnabled = not on
	end)
end

local function stop(power: number)
	if stopped then
		return
	end
	stopped = true
	lockInput(false)
	setNeedle(power)
	showResult(power)
	setExtrudedText(ui.Title, ui.TitleShadow, if power >= HitPower.ById.Launch.Min then "PERFECT!" else "LOCKED!")
	local callback = onStopCallback
	onStopCallback = nil
	if callback then
		callback(power)
	end
	local token = session
	task.delay(0.95, function()
		if session == token then
			PowerMeter.close()
		end
	end)
end

function PowerMeter.open(seconds: number, onStop: (number) -> ())
	if not built then
		build()
	end
	session += 1
	stopped = false
	onStopCallback = onStop
	openedAt = os.clock()
	ui.Gui.Enabled = true
	ui.Result.Visible = false
	ui.Incoming.Visible = false
	ui.Holder.Visible = true
	setExtrudedText(ui.Title, ui.TitleShadow, "TAP!")
	setNeedle(0)
	lockInput(true)
	-- Slide + pop in.
	ui.Holder.Position = UDim2.new(1, 40, 0.5, 20)
	Motion.target(ui.Holder, 0.6, 3.2, { Position = UDim2.new(1, -150, 0.5, 20) })
	ui.Holder.Rotation = 8
	Motion.target(ui.Holder, 0.45, 3, { Rotation = 0 })

	if renderConn then
		renderConn:Disconnect()
	end
	local token = session
	renderConn = RunService.RenderStepped:Connect(function()
		if session ~= token then
			return
		end
		local t = os.clock() - openedAt
		-- Idle life: title bob, shimmer sweep.
		ui.TitleFrame.Rotation = -4 + math.sin(t * 5) * 3
		ui.ShimmerGradient.Offset = Vector2.new(0, 1 - ((t * 0.9) % 2))
		if stopped then
			return
		end
		local power = HitPower.needle(t)
		setNeedle(power)
		ui.Timer.Size = UDim2.fromScale(math.clamp(1 - t / seconds, 0, 1), 1)
		if t >= seconds then
			stop(0.02) -- too slow = whiff
		end
	end)
end

function PowerMeter.announce(tierId: string)
	if not built then
		build()
	end
	session += 1
	local tier = HitPower.ById[tierId]
	if not tier then
		return
	end
	ui.Gui.Enabled = true
	ui.Holder.Visible = false
	ui.Incoming.Visible = true
	ui.IncomingSmall.Text = if tierId == "Bad" then "PHEW..." else "INCOMING..."
	setExtrudedText(ui.IncomingText, ui.IncomingShadow, tier.Word)
	ui.IncomingText.TextColor3 = tier.Color
	local base = ui.IncomingScaleBase or 1
	ui.IncomingScale.Scale = base * 0.3
	Motion.target(ui.IncomingScale, 0.42, 4.5, { Scale = base })
	local token = session
	task.delay(1.5, function()
		if session == token then
			PowerMeter.close()
		end
	end)
end

-- The server's word is final: if its result arrives while the meter is still running (lag, or the
-- meter timed out on the server first), lock the meter to that value.
function PowerMeter.settle(power: number)
	if built and not stopped then
		stop(power)
	end
end

-- What the attacker's own tap was (so other code can react without waiting for the server).
PowerMeter.Stopped = Instance.new("BindableEvent")

function PowerMeter.close()
	if not built then
		return
	end
	session += 1
	if not stopped then
		lockInput(false)
	end
	stopped = true
	onStopCallback = nil
	local token = session
	if ui.Holder.Visible then
		Motion.target(ui.Holder, 0.8, 3.5, { Position = UDim2.new(1, 80, 0.5, 20) })
	end
	if ui.Incoming.Visible then
		Motion.target(ui.IncomingScale, 0.9, 5, { Scale = 0 })
	end
	task.delay(0.35, function()
		if session == token then
			ui.Gui.Enabled = false
			if renderConn then
				renderConn:Disconnect()
				renderConn = nil
			end
		end
	end)
end

function PowerMeter.tap()
	if stopped or not built or os.clock() - openedAt < Config.Meter.ArmSeconds then
		return
	end
	local power = HitPower.needle(os.clock() - openedAt)
	stop(power)
	PowerMeter.Stopped:Fire(power)
end

-- Mouse and touch (keys go through the ContextActionService bind above).
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return -- landed on another button, e.g. Invite
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		PowerMeter.tap()
	end
end)

return PowerMeter
