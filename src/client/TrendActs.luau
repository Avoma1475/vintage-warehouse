-- The seated avatars act out the trend being played, on every client (everyone sees both players):
--   Dance Challenge  dancing in the chair, the moves changing every few beats
--   Speed Clap       clapping fast
--   Beat Drop        cupping headphones and nodding, then hyped on the drop; an early tap flinches
--                    and slumps
--   Bottle Flip      holding a bottle, then flicking it onto the table: it lands upright (cheer)
--                    or tips over (facepalm)
-- The server sends "Act" when play starts and "Did" when a player makes their move (flip / tap).
-- Acting stops when the round is revealed. Poses go through MatchFx's spring system.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Trends = require(Shared.Trends)
local MatchFx = require(script.Parent.MatchFx)
local Moves = require(script.Parent.Moves)
local Sfx = require(script.Parent.Sfx)
local Style = require(script.Parent.Style)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local TrendActs = {}

type State = {
	Token: number,
	Trend: string,
	Data: { [string]: any },
	Start: number,
	Did: boolean,
	DidAt: number,
	Score: any,
	Bottle: Model?,
	BottleFlying: boolean,
}
local acting: { [Model]: State } = setmetatable({}, { __mode = "k" }) :: any
local count = 0

------------------------------------------------------------------------------------------------
-- Bottle prop
------------------------------------------------------------------------------------------------
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- cylinders run along X; stand them up

local function makeBottle(): Model
	local model = Instance.new("Model")
	model.Name = "FlipBottle"
	local function piece(
		name: string,
		size: Vector3,
		color: Color3,
		material: Enum.Material,
		transparency: number
	): BasePart
		local p = Style.new("Part", {
			Name = name,
			Shape = Enum.PartType.Cylinder,
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Size = size,
			Color = color,
			Material = material,
			Transparency = transparency,
			Parent = model,
		})
		return p
	end
	local body = piece("Body", Vector3.new(1, 0.42, 0.42), Color3.fromRGB(70, 170, 220), Enum.Material.Glass, 0.3)
	piece("Label", Vector3.new(0.4, 0.45, 0.45), Color3.fromRGB(240, 240, 245), Enum.Material.SmoothPlastic, 0)
	piece("Neck", Vector3.new(0.3, 0.2, 0.2), Color3.fromRGB(70, 170, 220), Enum.Material.Glass, 0.3)
	piece("Cap", Vector3.new(0.1, 0.22, 0.22), Color3.fromRGB(230, 60, 60), Enum.Material.SmoothPlastic, 0)
	model.PrimaryPart = body
	model.Parent = workspace
	return model
end

-- Places the bottle so `cf` is its centre, standing along cf's up axis.
local function placeBottle(bottle: Model, cf: CFrame)
	local offsets = { Body = 0, Label = 0, Neck = 0.62, Cap = 0.8 }
	for _, part in bottle:GetChildren() do
		if part:IsA("BasePart") then
			part.CFrame = cf * CFrame.new(0, offsets[part.Name] or 0, 0) * UPRIGHT
		end
	end
end

local function holdBottle(character: Model, bottle: Model)
	local hand = character:FindFirstChild("RightHand") :: BasePart?
	if hand then
		local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local yaw = if root then root.CFrame - root.Position else CFrame.identity
		placeBottle(bottle, CFrame.new(hand.Position + Vector3.new(0, 0.55, 0)) * yaw)
	end
end

-- Toss from the hand onto the table in front: two flips, then upright or tipped over.
local function flipBottle(character: Model, state: State, landed: boolean)
	local bottle = state.Bottle
	local hand = character:FindFirstChild("RightHand") :: BasePart?
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not bottle or not hand or not root then
		return
	end
	state.BottleFlying = true
	local yaw = root.CFrame - root.Position
	local spot = root.Position + root.CFrame.LookVector * 2.4
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, bottle }
	local ground = workspace:Raycast(spot + Vector3.new(0, 6, 0), Vector3.new(0, -12, 0), params)
	local surface = if ground then ground.Position.Y else spot.Y
	local from = hand.Position + Vector3.new(0, 0.55, 0)
	local restOn = if landed
		then CFrame.new(spot.X, surface + 0.52, spot.Z) * yaw
		else CFrame.new(spot.X, surface + 0.22, spot.Z) * yaw * CFrame.Angles(
			math.rad(90),
			math.rad(math.random(-30, 30)),
			0
		)
	local to = restOn.Position
	local seconds = 0.75
	local spins = if landed then 2 else 1.75
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local alpha = math.clamp((os.clock() - t0) / seconds, 0, 1)
		if not bottle.Parent then
			conn:Disconnect()
			return
		end
		if alpha >= 1 then
			conn:Disconnect()
			placeBottle(bottle, restOn)
			if landed then
				Sfx.at("BottleLand", to)
			end
			return
		end
		local position = from:Lerp(to, alpha) + Vector3.new(0, math.sin(math.pi * alpha) * 3.5, 0)
		local spin = CFrame.Angles(-math.pi * 2 * spins * alpha, 0, 0)
		placeBottle(bottle, CFrame.new(position) * yaw * spin)
	end)
end

------------------------------------------------------------------------------------------------
-- Acting
------------------------------------------------------------------------------------------------
local function poseFor(state: State, t: number): Moves.Pose
	local trend = state.Trend
	if trend == "Dance" then
		return Moves.dance(t / 0.5, 6)
	elseif trend == "Clap" then
		return Moves.clap(t, 4.5)
	elseif trend == "BeatDrop" then
		if state.Did and state.Score >= Trends.FALSE_START then
			return if t - state.DidAt < 0.4 then Moves.facepalm(t) else Moves.slump(t)
		end
		return if t < state.Data.drop then Moves.headphones(t, 2) else Moves.hype(t)
	elseif trend == "BottleFlip" then
		if not state.Did then
			return Moves.holdBottle(t)
		end
		local since = t - state.DidAt
		if since < 0.18 then
			return Moves.flick()
		elseif since < 0.8 then
			return Moves.holdBottle(t) -- watching it fly
		end
		return if state.Score <= Trends.LAND then Moves.cheer(t) else Moves.facepalm(t)
	end
	return {}
end

local function stop(character: Model)
	local state = acting[character]
	if not state then
		return
	end
	acting[character] = nil
	local bottle = state.Bottle
	if bottle then
		task.delay(if state.BottleFlying then 2.5 else 0, function()
			bottle:Destroy()
		end)
	end
end

local function act(character: Model, trend: string, seconds: number, data: { [string]: any })
	stop(character)
	count += 1
	local state: State = {
		Token = count,
		Trend = trend,
		Data = data,
		Start = os.clock(),
		Did = false,
		DidAt = 0,
		Score = nil,
		Bottle = if trend == "BottleFlip" then makeBottle() else nil,
		BottleFlying = false,
	}
	acting[character] = state
	task.spawn(function()
		-- Runs a little past the timer so reactions (cheer / facepalm) finish before the reveal.
		while acting[character] == state and character.Parent and os.clock() - state.Start < seconds + 3 do
			local t = os.clock() - state.Start
			if state.Bottle and not state.BottleFlying then
				holdBottle(character, state.Bottle)
			end
			for name, degrees in poseFor(state, t) do
				if MatchFx.JOINTS[name] then
					MatchFx.pose(character, name, degrees, 1, 11) -- critically damped: follows smoothly, no wobble
				end
			end
			task.wait()
		end
		if acting[character] == state then
			stop(character)
			MatchFx.rest(character)
		end
	end)
end

local function did(character: Model, trend: string, score: any)
	local state = acting[character]
	if not state or state.Trend ~= trend or state.Did then
		return
	end
	state.Did = true
	state.DidAt = os.clock() - state.Start
	state.Score = score
	if trend == "BottleFlip" then
		flipBottle(character, state, score <= Trends.LAND)
	end
end

function TrendActs.start()
	Fx.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any, d: any)
		if kind == "Act" then
			for _, character in a do
				act(character, b, c, d)
			end
		elseif kind == "Did" then
			did(a, b, c)
		elseif kind == "Reveal" or kind == "Rest" or kind == "Pump" then
			for _, character in a do
				stop(character)
			end
		elseif kind == "Cower" then
			stop(a)
		end
	end)
end

return TrendActs
