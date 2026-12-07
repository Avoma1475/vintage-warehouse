-- Client side of the Poison Chip trend (see Server/PoisonChip for the rules).
--   * a banner at the bottom: what to do, both players' hearts, and a timer bar
--   * click / tap chips on the table: during HIDE you pick chips on your rival's grid, on YOUR TURN
--     you pick one from your own grid; the hovered chip glows
--   * a high camera looking down over your side of the table while the board is live
--   * skulls over poisoned chips you're allowed to know about (the ones you hid, or all of them for
--     spectators), and the eating animation everyone sees: reach, chip flies to the mouth, crunch,
--     and a green puff + slump if it was poison
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Trends = require(Shared.Trends)
local MatchFx = require(script.Parent.MatchFx)
local Motion = require(script.Parent.Motion)
local Sfx = require(script.Parent.Sfx)
local Style = require(script.Parent.Style)
local MatchClock = require(script.Parent.MatchClock)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote: RemoteEvent = Remotes:WaitForChild("Match")
local FxRemote: RemoteEvent = Remotes:WaitForChild("Fx")
local ChooseRemote: RemoteEvent = Remotes:WaitForChild("Choose")

local PoisonChip = {}

local localPlayer = Players.LocalPlayer
local new = Style.new

local POISON_GREEN = Color3.fromRGB(124, 214, 72)
local GRID_NAMES = { "BLUE", "RED" }

type State = {
	Board: Folder,
	Center: Vector3,
	Radius: number,
	Me: number,
	Phase: string,
	Eater: number,
	Hearts: { number },
	Picked: { [number]: boolean },
	Need: number,
	Ends: number,
	Seconds: number,
}
local state: State? = nil

local ui: { [string]: any } = {}
local hover: Highlight
local cameraOn = false
local ticking: Sound? = nil -- the countdown clip, while it plays
local savedCameraType = Enum.CameraType.Custom

------------------------------------------------------------------------------------------------
-- Banner
------------------------------------------------------------------------------------------------
local function build()
	local gui = new("ScreenGui", {
		Name = "PoisonChipUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 5,
		Enabled = false,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	ui.Gui = gui
	local holder = new("Frame", {
		Size = UDim2.fromOffset(520, 112),
		Position = UDim2.new(0.5, 0, 1, -20), -- bottom: the versus bar owns the top of the screen
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	ui.Holder = holder
	ui.Scale = new("UIScale", { Parent = holder })
	-- Chunky card: darker base under a glossy face, like the other HUD cards.
	new("Frame", {
		Size = UDim2.new(1, 0, 1, -6),
		Position = UDim2.fromOffset(0, 6),
		BackgroundColor3 = Style.darker(POISON_GREEN, 0.35),
		Parent = holder,
	}, { Style.corner(22), Style.stroke(3, Style.Navy, true) })
	local face = new("Frame", {
		Size = UDim2.new(1, 0, 1, -6),
		BackgroundColor3 = Style.White,
		Parent = holder,
	}, { Style.corner(22), Style.stroke(3, Style.Navy, true) })
	ui.Title = new("TextLabel", {
		Size = UDim2.new(1, -40, 0, 34),
		Position = UDim2.fromOffset(20, 8),
		BackgroundTransparency = 1,
		FontFace = Style.Title,
		TextScaled = true,
		TextColor3 = Style.Navy,
		Text = "☠️ POISON CHIP",
		Parent = face,
	})
	ui.Status = new("TextLabel", {
		Size = UDim2.new(1, -40, 0, 26),
		Position = UDim2.fromOffset(20, 44),
		BackgroundTransparency = 1,
		FontFace = Style.Body,
		TextScaled = true,
		TextColor3 = Style.Navy,
		Text = "",
		Parent = face,
	})
	ui.StatusScale = new("UIScale", { Parent = ui.Status })
	ui.MyHearts = new("TextLabel", {
		Size = UDim2.fromOffset(110, 26),
		Position = UDim2.fromOffset(16, 8),
		BackgroundTransparency = 1,
		FontFace = Style.Body,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		Parent = face,
	})
	ui.TheirHearts = new("TextLabel", {
		Size = UDim2.fromOffset(110, 26),
		Position = UDim2.new(1, -126, 0, 8),
		BackgroundTransparency = 1,
		FontFace = Style.Body,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
		Parent = face,
	})
	local track = new("Frame", {
		Size = UDim2.new(1, -40, 0, 10),
		Position = UDim2.new(0, 20, 1, -22),
		BackgroundColor3 = Color3.fromRGB(222, 226, 245),
		Parent = face,
	}, { Style.corner(5) })
	ui.Timer = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = POISON_GREEN,
		Parent = track,
	}, { Style.corner(5) })

	hover = new("Highlight", {
		Name = "ChipHover",
		FillColor = Color3.fromRGB(255, 240, 160),
		FillTransparency = 0.45,
		OutlineColor = Style.White,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		Enabled = false,
		Parent = gui,
	})
end

local function hearts(n: number): string
	if n <= 0 then
		return "☠️"
	end
	return string.rep("❤️", n) .. string.rep("🖤", math.max(Trends.CHIP_HEARTS - n, 0))
end

local function setStatus(text: string, color: Color3?)
	if ui.Status.Text ~= text then
		ui.Status.Text = text
		ui.Status.TextColor3 = color or Style.Navy
		ui.StatusScale.Scale = 1.25
		Motion.target(ui.StatusScale, 0.45, 6, { Scale = 1 })
	end
end

local function refresh()
	local s = state
	if not s then
		return
	end
	ui.MyHearts.Text = hearts(s.Hearts[1])
	ui.TheirHearts.Text = hearts(s.Hearts[2])
	local mine = GRID_NAMES[s.Me]
	local theirs = GRID_NAMES[3 - s.Me]
	if s.Phase == "hide" then
		local count = 0
		for _ in s.Picked do
			count += 1
		end
		if count >= s.Need then
			setStatus("Poison hidden! Waiting for your rival... 🤫", POISON_GREEN)
		else
			setStatus(`Click {s.Need - count} chip(s) on the {theirs} grid to poison them!`)
		end
	elseif s.Phase == "turn" then
		if s.Eater == s.Me then
			setStatus(`YOUR TURN: eat a chip from your {mine} grid! 😬`, Style.Colors.Lose)
		else
			setStatus("Rival is picking a chip... 👀")
		end
	end
end

------------------------------------------------------------------------------------------------
-- Camera: high over your own side, looking across the board.
------------------------------------------------------------------------------------------------
local function myToward(s: State): Vector3
	-- Direction from the board centre toward my seat: my grid is the chips of grid Me.
	local sum, n = Vector3.zero, 0
	for _, chip in s.Board:GetChildren() do
		if chip.Name == "Chip" and chip:GetAttribute("Grid") == s.Me then
			sum += (chip :: BasePart).Position
			n += 1
		end
	end
	if n == 0 then
		local character = localPlayer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			return Vector3.zAxis
		end
		sum, n = root.Position, 1
	end
	local d = sum / n - s.Center
	d = Vector3.new(d.X, 0, d.Z)
	return if d.Magnitude > 0.01 then d.Unit else Vector3.zAxis
end

local cameraToward = Vector3.zAxis
local function cameraOnBoard(s: State)
	local camera = workspace.CurrentCamera
	if not cameraOn then
		cameraOn = true
		savedCameraType = camera.CameraType
		cameraToward = myToward(s)
		camera.CameraType = Enum.CameraType.Scriptable
	end
end

-- Your own avatar sits between the camera and the board, so it's faded out on your screen only.
local function setSelfHidden(hidden: boolean)
	local character = localPlayer.Character
	if not character then
		return
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function cameraOff()
	if cameraOn then
		cameraOn = false
		workspace.CurrentCamera.CameraType = savedCameraType
		setSelfHidden(false)
	end
end

RunService:BindToRenderStep("PoisonChipCamera", Enum.RenderPriority.Camera.Value + 2, function(dt)
	local s = state
	if not cameraOn or not s then
		return
	end
	local camera = workspace.CurrentCamera
	local r = s.Radius
	-- Steep, nearly top-down view from above your own side so both grids read clearly.
	local eye = s.Center + cameraToward * (r * 0.9 + 1) + Vector3.new(0, r * 2.2 + 4, 0)
	local goal = CFrame.lookAt(eye, s.Center - cameraToward * (r * 0.1))
	camera.CFrame = camera.CFrame:Lerp(goal, 1 - math.exp(-6 * dt))
	setSelfHidden(true) -- every frame: the default camera scripts reset this as they update
end)

------------------------------------------------------------------------------------------------
-- Picking chips
------------------------------------------------------------------------------------------------
local function pickedCount(s: State): number
	local count = 0
	for _ in s.Picked do
		count += 1
	end
	return count
end

local function pickable(chip: Instance): boolean
	local s = state
	if not s or chip.Name ~= "Chip" or chip.Parent ~= s.Board then
		return false
	end
	local grid = chip:GetAttribute("Grid")
	if s.Phase == "hide" then
		local count = 0
		for _ in s.Picked do
			count += 1
		end
		return grid == 3 - s.Me and count < s.Need and not s.Picked[chip:GetAttribute("Cell") :: number]
	elseif s.Phase == "turn" then
		return s.Eater == s.Me and grid == s.Me
	end
	return false
end

local function chipAt(screen: Vector2): BasePart?
	local s = state
	if not s then
		return nil
	end
	local ray = workspace.CurrentCamera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { s.Board }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 200, params)
	if hit and pickable(hit.Instance) then
		return hit.Instance :: BasePart
	end
	return nil
end

local function choose(chip: BasePart)
	local s = state
	if not s or MatchClock.paused() then
		return -- paused: someone got knocked over, no picks until it resumes
	end
	local cell = chip:GetAttribute("Cell") :: number
	if s.Phase == "hide" then
		s.Picked[cell] = true -- optimistic; the server's "picked" reply is the truth
	elseif s.Phase == "turn" then
		s.Phase = "wait" -- one bite per turn
		setStatus("Crunch... 😬")
	end
	Sfx.play("Pick")
	ChooseRemote:FireServer(cell)
	refresh()
end

RunService.RenderStepped:Connect(function()
	if not hover then
		return -- not built yet
	end
	if not state then
		hover.Enabled = false
		return
	end
	local s = state :: State
	local left = s.Ends - MatchClock.now()
	if s.Phase ~= "wait" and s.Ends > 0 then
		ui.Timer.Size = UDim2.fromScale(math.clamp(left / s.Seconds, 0, 1), 1)
	end
	-- Countdown ticking for the last 3 seconds while it's on you to click; stops the moment you do.
	local mustAct = (s.Phase == "hide" and pickedCount(s) < s.Need) or (s.Phase == "turn" and s.Eater == s.Me)
	if mustAct and left > 0 and left <= 3 then
		if not ticking then
			ticking = Sfx.play("Tick")
		end
	elseif ticking then
		Sfx.stop(ticking)
		ticking = nil
	end
	if UserInputService.MouseEnabled then
		local chip = chipAt(UserInputService:GetMouseLocation())
		hover.Adornee = chip
		hover.Enabled = chip ~= nil
	else
		hover.Enabled = false
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not state then
		return
	end
	local isClick = input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
	if not isClick then
		return
	end
	local pos = if input.UserInputType == Enum.UserInputType.Touch
		then Vector2.new(input.Position.X, input.Position.Y + game:GetService("GuiService"):GetGuiInset().Y)
		else UserInputService:GetMouseLocation()
	local chip = chipAt(pos)
	if chip then
		choose(chip)
	end
end)

------------------------------------------------------------------------------------------------
-- Skulls and the eating animation
------------------------------------------------------------------------------------------------
local function findChip(board: Instance, grid: number, cell: number): BasePart?
	for _, chip in board:GetChildren() do
		if chip.Name == "Chip" and chip:GetAttribute("Grid") == grid and chip:GetAttribute("Cell") == cell then
			return chip :: BasePart
		end
	end
	return nil
end

-- Parented to the chip, so it disappears the moment the chip is eaten.
local function markPoison(chip: BasePart)
	if chip:FindFirstChild("PoisonMark") then
		return
	end
	local gui = new("BillboardGui", {
		Name = "PoisonMark",
		Size = UDim2.fromScale(1.1, 1.1),
		StudsOffset = Vector3.new(0, chip.Size.Z * 0.75, 0),
		LightInfluence = 0,
		AlwaysOnTop = true,
		MaxDistance = 60,
		Adornee = chip,
		Parent = chip,
	})
	local label = new("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		TextScaled = true,
		Text = "☠️",
		TextTransparency = 0.15,
		Parent = gui,
	})
	local scale = new("UIScale", { Scale = 0.2, Parent = label })
	Motion.target(scale, 0.45, 5, { Scale = 1 })
end

local function headOf(character: Model?): BasePart?
	return character and character:FindFirstChild("Head") :: BasePart?
end

local function burst(at: Vector3, color: Color3, count: number, size: number, speed: number)
	for _ = 1, count do
		local bit = new("Part", {
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Material = Enum.Material.SmoothPlastic,
			Color = color,
			Size = Vector3.one * size * (0.5 + math.random() * 0.6),
			CFrame = CFrame.new(at),
			Parent = workspace,
		})
		local dir = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5).Unit
		local tween = TweenService:Create(
			bit,
			TweenInfo.new(0.45 + math.random() * 0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CFrame = CFrame.new(at + dir * speed + Vector3.new(0, -0.6, 0)), Transparency = 1, Size = bit.Size * 0.4 }
		)
		tween:Play()
		tween.Completed:Once(function()
			bit:Destroy()
		end)
	end
end

local function eat(character: Model, from: CFrame, size: Vector3, poisoned: boolean)
	local head = headOf(character)
	-- Reach for it, then bring it up to the mouth.
	MatchFx.pose(character, "RightArm", Vector3.new(65, 0, 0), 0.8, 9)
	MatchFx.pose(character, "RightElbow", Vector3.new(15, 0, 0), 0.8, 9)
	MatchFx.pose(character, "Neck", Vector3.new(-12, 0, 0), 0.8, 7)
	local chip = new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Color = Color3.fromRGB(240, 204, 122),
		Material = Enum.Material.Sand,
		Size = size,
		CFrame = from,
		Parent = workspace,
	}, { new("SpecialMesh", { MeshType = Enum.MeshType.Sphere }) })
	task.delay(0.18, function()
		MatchFx.pose(character, "RightArm", Vector3.new(125, 0, -30), 0.8, 9)
		MatchFx.pose(character, "RightElbow", Vector3.new(105, 0, 0), 0.8, 9)
		MatchFx.pose(character, "Neck", Vector3.new(5, 0, 0), 0.8, 7)
		local mouth = if head then (head.CFrame * CFrame.new(0, -0.25, -0.6)).Position else from.Position
		local tween = TweenService:Create(
			chip,
			TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ CFrame = CFrame.new(mouth) * from.Rotation, Size = size * 0.6 }
		)
		tween:Play()
		tween.Completed:Wait()
		chip:Destroy()
		burst(mouth, Color3.fromRGB(240, 204, 122), 7, 0.18, 1.2) -- crunch
		Sfx.at("Crunch", mouth)
		task.wait(0.15)
		if poisoned then
			burst(mouth, POISON_GREEN, 14, 0.35, 2.4)
			task.delay(0.35, Sfx.at, "Poison", mouth) -- after the crunch: the bite, then the gag
			-- Clutch the throat and slump.
			MatchFx.pose(character, "RightArm", Vector3.new(110, 0, -15), 0.6, 8)
			MatchFx.pose(character, "LeftArm", Vector3.new(95, 0, 20), 0.6, 8)
			MatchFx.pose(character, "Neck", Vector3.new(-28, 0, 10), 0.5, 6)
			MatchFx.pose(character, "Waist", Vector3.new(-14, 0, 0), 0.6, 6)
			if character == localPlayer.Character then
				local tint = new(
					"ColorCorrectionEffect",
					{ TintColor = Color3.fromRGB(190, 255, 170), Parent = workspace.CurrentCamera }
				)
				TweenService:Create(tint, TweenInfo.new(1.4), { TintColor = Color3.new(1, 1, 1) }):Play()
				task.delay(1.5, function()
					tint:Destroy()
				end)
			end
			task.wait(1.1)
		else
			MatchFx.pose(character, "RightArm", Vector3.new(30, 0, 0), 0.8, 6)
			MatchFx.pose(character, "RightElbow", Vector3.new(20, 0, 0), 0.8, 6)
			task.wait(0.4)
		end
		MatchFx.rest(character)
	end)
end

------------------------------------------------------------------------------------------------
-- Wiring
------------------------------------------------------------------------------------------------
local function finish()
	state = nil
	Sfx.stop(ticking)
	ticking = nil
	cameraOff()
	hover.Enabled = false
	ui.Gui.Enabled = false
end

local function onChip(data)
	if data.phase == "done" then
		finish()
		return
	end
	if data.phase == "picked" then
		local s = state
		if s then
			table.clear(s.Picked)
			for _, cell in data.picked do
				s.Picked[cell] = true
				local chip = findChip(s.Board, data.grid, cell)
				if chip then
					markPoison(chip)
				end
			end
			refresh()
		end
		return
	end
	local s = state
	if not s or s.Board ~= data.board then
		s = {
			Board = data.board,
			Center = data.center,
			Radius = data.radius,
			Me = data.me,
			Phase = "wait",
			Eater = 0,
			Hearts = data.hearts,
			Picked = {},
			Need = Trends.CHIP_POISONS,
			Ends = 0,
			Seconds = 1,
		}
		state = s
		ui.Gui.Enabled = true
		ui.Scale.Scale = 0.3
		Motion.target(ui.Scale, 0.5, 4, { Scale = 1 })
	end
	local st = s :: State
	st.Hearts = data.hearts
	if data.phase == "hide" then
		st.Phase = "hide"
		st.Need = data.need
		st.Seconds = data.seconds
		st.Ends = MatchClock.now() + data.seconds
		cameraOnBoard(st)
	elseif data.phase == "turn" then
		st.Phase = "turn"
		st.Eater = data.eater
		st.Seconds = data.seconds
		st.Ends = MatchClock.now() + data.seconds
		ui.Timer.BackgroundColor3 = if data.eater == st.Me then Style.Colors.Lose else Style.Colors.VS
		if data.eater == st.Me then
			Sfx.play("YourTurn")
		end
		cameraOnBoard(st)
	elseif data.phase == "ate" then
		st.Phase = "wait"
		local mine = data.eater == st.Me
		if data.poisoned then
			setStatus(
				if mine then "POISONED! 🤢 -1 ❤️" else "They ate the POISON! 🤢",
				if mine then Style.Colors.Lose else POISON_GREEN
			)
		else
			setStatus(if mine then "Phew... safe! 😋" else "Safe chip. 😤", Style.Navy)
		end
	end
	refresh()
end

function PoisonChip.start()
	build()
	MatchRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Chip" then
			onChip(data)
		elseif kind == "End" or kind == "Abort" then
			finish()
		end
	end)
	FxRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any, d: any)
		if kind == "ChipPoison" then
			for _, entry in b do
				local chip = findChip(a, entry[1], entry[2])
				if chip then
					markPoison(chip)
				end
			end
		elseif kind == "ChipEat" then
			eat(a, b, c, d)
		end
	end)
	localPlayer.CharacterAdded:Connect(finish)
end

return PoisonChip
