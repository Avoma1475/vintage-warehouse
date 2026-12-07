-- Aim phase before the power meter (attacker only). A dotted launch arc comes off the victim;
-- swing it left/right and raise/lower it, then lock it in, looking around freely meanwhile. Sends (yaw, pitch) in
-- degrees on Remotes.Aim. Yaw 0 = straight back from the attacker, positive = to the attacker's left
-- (the server rotates the same way). The arc shows direction and height; the meter decides how far.
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local CineCam = require(script.Parent.CineCam)
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote: RemoteEvent = Remotes:WaitForChild("Match")
local AimRemote: RemoteEvent = Remotes:WaitForChild("Aim")
local localPlayer = Players.LocalPlayer
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local AimPicker = {}

local YAW_RATE = 90 -- degrees per second while held
local PITCH_RATE = 60
local DOTS = 22
local PANEL = Color3.fromRGB(44, 44, 62)
local ARC_NEAR = Color3.fromRGB(255, 236, 140)
local ARC_FAR = Color3.fromRGB(255, 255, 255)

local session = 0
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

local function fxPart(props: { [string]: any }, parent: Instance): BasePart
	local part = Style.new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
	})
	for k, v in props do
		(part :: any)[k] = v
	end
	part.Parent = parent
	return part
end

local function open(data: { seconds: number, origin: Vector3, away: Vector3 })
	clear()
	local my = session
	local A = Config.Aim
	local yaw, pitch = 0, A.DefaultPitch
	local held = { Left = false, Right = false, Up = false, Down = false }
	local locked = false

	-- World arc, only on this client.
	local folder = Style.new("Folder", { Name = "AimArc", Parent = workspace })
	own(function()
		folder:Destroy()
	end)
	local dots = {}
	for i = 1, DOTS do
		dots[i] = fxPart({
			Shape = Enum.PartType.Ball,
			Color = ARC_NEAR:Lerp(ARC_FAR, i / DOTS),
			Size = Vector3.one * (0.6 - 0.25 * i / DOTS),
		}, folder)
	end

	-- Panel at the bottom of the screen.
	local gui = Style.new("ScreenGui", {
		Name = "AimPicker",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 6,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	own(function()
		gui:Destroy()
	end)
	local panel = Style.chunky({
		Color = PANEL,
		Size = UDim2.fromOffset(440, if isTouch then 236 else 168),
		Position = UDim2.new(0.5, 0, 1, 260),
		AnchorPoint = Vector2.new(0.5, 1),
		Depth = 8,
		Radius = 24,
		Parent = gui,
	})
	Motion.target(panel.Holder, 0.62, 2.8, { Position = UDim2.new(0.5, 0, 1, -24) })
	local face = panel.Face
	Style.text({
		Size = UDim2.new(1, -30, 0, 36),
		Position = UDim2.fromOffset(15, 10),
		Text = "AIM YOUR SMACK!",
		Parent = face,
	}, 3)
	local readout = Style.text({
		Size = UDim2.new(1, -30, 0, 22),
		Position = UDim2.fromOffset(15, 48),
		FontFace = Style.Body,
		Text = "Point the arc where you want them to fly",
		Parent = face,
	}, 2)
	Style.text({
		Size = UDim2.new(1, -30, 0, 18),
		Position = UDim2.fromOffset(15, 72),
		FontFace = Style.Body,
		TextColor3 = Color3.fromRGB(190, 194, 220),
		Text = if isTouch
			then "Hold the arrows, swipe to look around, then LOCK IN"
			else "A/D aim  •  W/S height  •  drag to look  •  scroll to zoom",
		Parent = face,
	}, 1)
	local track = Style.new("Frame", {
		Size = UDim2.new(1, -40, 0, 10),
		Position = UDim2.fromOffset(20, 96),
		BackgroundColor3 = Color3.fromRGB(22, 22, 32),
		Parent = face,
	}, { Style.corner(5) })
	local fill = Style.new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Style.Colors.Gold,
		BorderSizePixel = 0,
		Parent = track,
	}, { Style.corner(5) })

	local function lock()
		if locked or session ~= my then
			return
		end
		locked = true
		AimRemote:FireServer(yaw, pitch)
		readout.Text = "LOCKED IN!"
		readout.TextColor3 = Style.Colors.Win
		for _, dot in dots do
			dot.Color = Style.Colors.Win
		end
		task.delay(0.35, function()
			if session == my then
				clear()
			end
		end)
	end

	-- Buttons: LOCK IN always, plus hold-to-move arrows on touch screens.
	local function button(text: string, color: Color3, size: UDim2, position: UDim2)
		local chunky =
			Style.chunky({ Color = color, Size = size, Position = position, Depth = 6, Radius = 16, Parent = face })
		Style.text({
			Size = UDim2.new(1, -12, 1, -14),
			Position = UDim2.fromOffset(6, 4),
			Text = text,
			Parent = chunky.Face,
		}, 2)
		return Style.new("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			ZIndex = 10,
			Parent = chunky.Holder,
		})
	end
	local lockButton = button(
		if isTouch then "LOCK IN" else "LOCK IN (E)",
		Style.Colors.Win,
		UDim2.fromOffset(200, 44),
		UDim2.new(0.5, -100, 0, 114)
	)
	lockButton.Activated:Connect(lock)
	if isTouch then
		for i, spec in { { "⬅️", "Left" }, { "⬆️", "Up" }, { "⬇️", "Down" }, { "➡️", "Right" } } do
			local hold = button(
				spec[1],
				if i % 2 == 0 then Style.Colors.Paper else Style.Colors.VS,
				UDim2.fromOffset(84, 56),
				UDim2.new(0.5, (i - 2.5) * 96 - 42, 0, 166)
			)
			local dir = spec[2]
			hold.InputBegan:Connect(function(input)
				if
					input.UserInputType == Enum.UserInputType.Touch
					or input.UserInputType == Enum.UserInputType.MouseButton1
				then
					held[dir] = true
				end
			end)
			hold.InputEnded:Connect(function(input)
				if
					input.UserInputType == Enum.UserInputType.Touch
					or input.UserInputType == Enum.UserInputType.MouseButton1
				then
					held[dir] = false
				end
			end)
		end
	end

	-- Keys sit above movement/camera controls and are sunk so Space doesn't stand you up.
	local keyDir = {
		[Enum.KeyCode.A] = "Left",
		[Enum.KeyCode.Left] = "Left",
		[Enum.KeyCode.DPadLeft] = "Left",
		[Enum.KeyCode.D] = "Right",
		[Enum.KeyCode.Right] = "Right",
		[Enum.KeyCode.DPadRight] = "Right",
		[Enum.KeyCode.W] = "Up",
		[Enum.KeyCode.Up] = "Up",
		[Enum.KeyCode.DPadUp] = "Up",
		[Enum.KeyCode.S] = "Down",
		[Enum.KeyCode.Down] = "Down",
		[Enum.KeyCode.DPadDown] = "Down",
	}
	local lockKeys =
		{ Enum.KeyCode.E, Enum.KeyCode.Space, Enum.KeyCode.Return, Enum.KeyCode.ButtonA, Enum.KeyCode.ButtonX }
	local keys = table.clone(lockKeys)
	for key in keyDir do
		table.insert(keys, key)
	end
	ContextActionService:BindActionAtPriority("RPSAim", function(_, state, input)
		local dir = keyDir[input.KeyCode]
		if dir then
			held[dir] = state == Enum.UserInputState.Begin
		elseif state == Enum.UserInputState.Begin then
			lock()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 60, table.unpack(keys))
	own(function()
		ContextActionService:UnbindAction("RPSAim")
	end)

	local function draw()
		local dir = CFrame.Angles(0, math.rad(yaw), 0):VectorToWorldSpace(data.away)
		local p = math.rad(pitch)
		-- A fast preview over a short stretch reads as a near-straight aim line with a slight droop.
		local speed = A.PreviewSpeed
		local v = dir * (speed * math.cos(p)) + Vector3.yAxis * (speed * math.sin(p))
		local g = workspace.Gravity
		local duration = A.PreviewLength / speed
		for i, dot in dots do
			local t = duration * (i / DOTS)
			dot.Position = data.origin + v * t - Vector3.yAxis * (0.5 * g * t * t)
		end
	end

	-- Look-around camera: behind the body, looking down the aim line, and it follows the aim as you
	-- turn it. Drag (right mouse, or left mouse off the panel), swipe, or use the right stick to look
	-- around; scroll or pinch to zoom. Never ends up inside a wall.
	local look = { Yaw = 0, Pitch = 22, Distance = 22, Stick = Vector2.zero }
	local dragging = false
	local mapParams = RaycastParams.new()
	mapParams.FilterType = Enum.RaycastFilterType.Include
	local function aimCamera()
		local aim = CFrame.Angles(0, math.rad(yaw), 0):VectorToWorldSpace(data.away)
		aim = Vector3.new(aim.X, 0, aim.Z).Unit
		local heading = CFrame.Angles(0, math.rad(look.Yaw), 0):VectorToWorldSpace(aim)
		local p = math.rad(look.Pitch)
		local gaze = heading * math.cos(p) - Vector3.yAxis * math.sin(p)
		-- Look a little way down the line, so where it's heading is in the middle of the shot.
		local focus = data.origin + aim * (look.Distance * 0.55) + Vector3.yAxis * 1.5
		local spot = focus - gaze * look.Distance
		local map = workspace:FindFirstChild("Map")
		if map then
			mapParams.FilterDescendantsInstances = { map }
			local hit = workspace:Raycast(focus, spot - focus, mapParams)
			if hit then
				spot = focus + (spot - focus).Unit * math.max(hit.Distance - 1, 2)
			end
		end
		CineCam.shot(CFrame.lookAt(spot, focus), 62, 14)
	end
	local function setDragging(on: boolean)
		dragging = on
		UserInputService.MouseBehavior = if on
			then Enum.MouseBehavior.LockCurrentPosition
			else Enum.MouseBehavior.Default
	end
	own(function()
		if dragging then
			setDragging(false)
		end
	end)
	local inputs = {
		UserInputService.InputBegan:Connect(function(input, processed)
			local kind = input.UserInputType
			if
				kind == Enum.UserInputType.MouseButton2
				or (kind == Enum.UserInputType.MouseButton1 and not processed)
			then
				setDragging(true)
			end
		end),
		UserInputService.InputEnded:Connect(function(input)
			local kind = input.UserInputType
			if
				dragging and (kind == Enum.UserInputType.MouseButton2 or kind == Enum.UserInputType.MouseButton1)
			then
				setDragging(false)
			elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
				look.Stick = Vector2.zero
			end
		end),
		UserInputService.InputChanged:Connect(function(input, processed)
			if input.UserInputType == Enum.UserInputType.MouseMovement and dragging then
				look.Yaw -= input.Delta.X * 0.3
				look.Pitch = math.clamp(look.Pitch + input.Delta.Y * 0.25, -5, 70)
			elseif input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
				look.Distance = math.clamp(look.Distance - input.Position.Z * 2.5, 10, 48)
			elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
				local stick = Vector2.new(input.Position.X, input.Position.Y)
				look.Stick = if stick.Magnitude > 0.15 then stick else Vector2.zero
			end
		end),
		UserInputService.TouchMoved:Connect(function(touch, processed)
			if not processed then
				look.Yaw -= touch.Delta.X * 0.35
				look.Pitch = math.clamp(look.Pitch + touch.Delta.Y * 0.3, -5, 70)
			end
		end),
	}
	local pinchFrom = look.Distance
	table.insert(
		inputs,
		UserInputService.TouchPinch:Connect(function(_, scale, _, state, processed)
			if processed then
				return
			end
			if state == Enum.UserInputState.Begin then
				pinchFrom = look.Distance
			else
				look.Distance = math.clamp(pinchFrom / math.max(scale, 0.1), 10, 48)
			end
		end)
	)
	own(function()
		for _, c in inputs do
			c:Disconnect()
		end
	end)

	local t0 = os.clock()
	local conn = RunService.RenderStepped:Connect(function(dt)
		if locked then
			return
		end
		local turn = (if held.Left then 1 else 0) - (if held.Right then 1 else 0)
		local lift = (if held.Up then 1 else 0) - (if held.Down then 1 else 0)
		yaw = math.clamp(yaw + turn * YAW_RATE * dt, -A.MaxYaw, A.MaxYaw)
		pitch = math.clamp(pitch + lift * PITCH_RATE * dt, A.MinPitch, A.MaxPitch)
		look.Yaw -= look.Stick.X * 120 * dt
		look.Pitch = math.clamp(look.Pitch - look.Stick.Y * 90 * dt, -5, 70)
		draw()
		aimCamera()
		local alpha = math.clamp((os.clock() - t0) / data.seconds, 0, 1)
		fill.Size = UDim2.fromScale(1 - alpha, 1)
		if alpha >= 1 then
			lock()
		end
	end)
	own(function()
		conn:Disconnect()
	end)
	draw()
	aimCamera()
end

function AimPicker.start()
	MatchRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Aim" then
			open(data)
		elseif kind == "Meter" or kind == "End" or kind == "Abort" then
			clear()
		end
	end)
	localPlayer.CharacterAdded:Connect(clear)
end

return AimPicker
