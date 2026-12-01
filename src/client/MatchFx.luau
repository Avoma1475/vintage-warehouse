-- Everything players see happen to the bodies at a station, on every client:
--   * spring-driven poses layered over the sit animation (fist pumps, the throw, wind-up, chop,
--     follow-through, laughing, head-clutch), with anticipation/hold/settle timing from the
--     Animation Deep Dive notes and a hit-stop freeze on contact
--   * thinking "?" bubbles, the thrown-hand bubbles, the comic CLANG burst, dizzy stars, a white hit
--     flash and camera shake.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Spring = require(Shared.Spring)
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)
local CameraShake = require(script.Parent.CameraShake)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")
local localPlayer = Players.LocalPlayer

local MatchFx = {}
MatchFx.Impact = Instance.new("BindableEvent") -- (victim, attacker)

------------------------------------------------------------------------------------------------
-- Spring poses. Each joint's offset is an XYZ rotation in degrees springing toward a goal; every
-- frame after the Animator runs we write Transform = offset * animatedTransform. This works for
-- Motor6D and for the kinematic AnimationConstraints of upgraded avatars.
------------------------------------------------------------------------------------------------
type Joint = Motor6D | AnimationConstraint
type PoseState = {
	X: { number },
	V: { number },
	G: { number },
	Damping: number,
	Freq: number,
	Raw: CFrame?,
	LastSet: CFrame?,
	FrozenUntil: number,
}

local poses: { [Joint]: PoseState } = setmetatable({}, { __mode = "k" }) :: any

local JOINTS = {
	RightArm = { "RightUpperArm", "RightShoulder" },
	LeftArm = { "LeftUpperArm", "LeftShoulder" },
	Neck = { "Head", "Neck" },
	Waist = { "UpperTorso", "Waist" },
}

local function joint(character: Model?, which: string): Joint?
	if not character then
		return nil
	end
	local spec = JOINTS[which]
	local part = character:FindFirstChild(spec[1])
	local j = part and part:FindFirstChild(spec[2])
	if j and (j:IsA("Motor6D") or j:IsA("AnimationConstraint")) then
		return j :: Joint
	end
	return nil
end

-- Spring a joint toward `degrees`. Lower freq = slower; damping < 1 overshoots for a bouncy settle.
local function pose(character: Model?, which: string, degrees: Vector3, damping: number, freq: number)
	local j = joint(character, which)
	if not j then
		return
	end
	local state = poses[j]
	if not state then
		state = {
			X = { 0, 0, 0 },
			V = { 0, 0, 0 },
			G = { 0, 0, 0 },
			Damping = damping,
			Freq = freq,
			Raw = nil,
			LastSet = nil,
			FrozenUntil = 0,
		}
		poses[j] = state
	end
	state.G = { degrees.X, degrees.Y, degrees.Z }
	state.Damping = damping
	state.Freq = freq
end

local function freeze(character: Model?, seconds: number)
	local until_ = os.clock() + seconds
	for which in JOINTS do
		local j = joint(character, which)
		local state = j and poses[j]
		if state then
			state.FrozenUntil = until_
			state.V = { 0, 0, 0 }
		end
	end
end

local function rest(character: Model?, freq: number?)
	for which in JOINTS do
		pose(character, which, Vector3.zero, 0.85, freq or 3)
	end
end

RunService.Stepped:Connect(function(_, dt)
	local now = os.clock()
	for j, state in poses do
		if not j.Parent then
			poses[j] = nil
			continue
		end
		local settled = true
		if now >= state.FrozenUntil then
			for i = 1, 3 do
				state.X[i], state.V[i] = Spring.step(state.X[i], state.V[i], state.G[i], state.Damping, state.Freq, dt)
				if math.abs(state.X[i] - state.G[i]) > 0.05 or math.abs(state.V[i]) > 0.05 then
					settled = false
				end
			end
		else
			settled = false
		end
		local offset = CFrame.Angles(math.rad(state.X[1]), math.rad(state.X[2]), math.rad(state.X[3]))
		-- If nothing animated this joint since our last write, reuse the last animated value instead of stacking.
		local transform = j.Transform
		local raw = if state.LastSet and transform == state.LastSet then state.Raw or CFrame.identity else transform
		state.Raw = raw
		local result = offset * raw
		j.Transform = result
		state.LastSet = result
		if settled and state.G[1] == 0 and state.G[2] == 0 and state.G[3] == 0 then
			j.Transform = raw
			poses[j] = nil
		end
	end
end)

------------------------------------------------------------------------------------------------
-- Bubbles over heads
------------------------------------------------------------------------------------------------
local bubbles: { [Model]: BillboardGui } = setmetatable({}, { __mode = "k" }) :: any

local function clearBubble(character: Model)
	local old = bubbles[character]
	bubbles[character] = nil
	if old then
		local scale = old:FindFirstChild("Scale", true)
		if scale then
			Motion.target(scale, 1, 5, { Scale = 0 })
		end
		task.delay(0.25, function()
			old:Destroy()
		end)
	end
end

local function bubble(character: Model, color: Color3, text: string, bob: boolean)
	clearBubble(character)
	local head = character:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local gui = Style.new("BillboardGui", {
		Name = "RPSBubble",
		Size = UDim2.fromScale(2.5, 2.5),
		StudsOffset = Vector3.new(0, 3.1, 0),
		LightInfluence = 0,
		Adornee = head,
		MaxDistance = 90,
	})
	local holder = Style.new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	local scale = Style.new("UIScale", { Name = "Scale", Scale = 0, Parent = holder })
	-- Speech tail
	Style.new("Frame", {
		Size = UDim2.fromScale(0.26, 0.26),
		Position = UDim2.fromScale(0.5, 0.86),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = holder,
	}, { Style.stroke(3, nil, true) })
	Style.new("Frame", {
		Size = UDim2.fromScale(0.86, 0.86),
		Position = UDim2.fromScale(0.5, 0.45),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = holder,
	}, {
		Style.corner(),
		Style.stroke(4, nil, true),
		Style.new("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(Style.lighter(color, 0.3), color),
		}),
		Style.text({
			Size = UDim2.fromScale(0.78, 0.78),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Text = text,
			FontFace = Style.Title,
		}),
	})
	gui.Parent = head
	bubbles[character] = gui
	Motion.target(scale, 0.45, 4.5, { Scale = 1 })
	if bob then
		task.spawn(function()
			local t0 = os.clock()
			while bubbles[character] == gui and gui.Parent do
				gui.StudsOffset = Vector3.new(0, 3.1 + math.sin((os.clock() - t0) * 6) * 0.15, 0)
				holder.Rotation = math.sin((os.clock() - t0) * 3) * 6
				task.wait()
			end
		end)
	end
end

------------------------------------------------------------------------------------------------
-- Impact effects
------------------------------------------------------------------------------------------------
local IMPACT_WORDS = { "CLANG!", "BONK!", "DONG!", "CLONK!", "PANG!" }

local function comicBurst(victim: Model)
	local head = victim:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local gui = Style.new("BillboardGui", {
		Size = UDim2.fromScale(4.4, 4.4),
		StudsOffset = Vector3.new(math.random(-10, 10) / 10, 2, 0),
		LightInfluence = 0,
		Adornee = head,
		MaxDistance = 120,
	})
	local group = Style.new("CanvasGroup", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Rotation = math.random(-14, 14),
		Parent = gui,
	})
	local scale = Style.new("UIScale", { Scale = 0.2, Parent = group })
	Style.burst({ Color = Style.Colors.Gold, Size = UDim2.fromScale(1, 1), Parent = group, Points = 4 })
	Style.burst({ Color = Style.Colors.Rock, Size = UDim2.fromScale(0.72, 0.72), Parent = group, Points = 3 })
	Style.text({
		Size = UDim2.fromScale(0.9, 0.34),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Text = IMPACT_WORDS[math.random(1, #IMPACT_WORDS)],
		ZIndex = 5,
		Parent = group,
	}, 4)
	gui.Parent = head
	Motion.target(scale, 0.4, 5, { Scale = 1 })
	task.delay(0.55, function()
		Motion.target(group, 1, 2.5, { GroupTransparency = 1 })
		Motion.target(gui, 1, 1.5, { StudsOffset = gui.StudsOffset + Vector3.new(0, 1.2, 0) })
	end)
	task.delay(1.4, function()
		gui:Destroy()
	end)
end

local function dizzyStars(victim: Model)
	local head = victim:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local gui = Style.new("BillboardGui", {
		Size = UDim2.fromScale(3.2, 1.6),
		StudsOffset = Vector3.new(0, 1.4, 0),
		LightInfluence = 0,
		Adornee = head,
		MaxDistance = 80,
	})
	local stars = {}
	for i = 1, 3 do
		stars[i] = Style.text({
			Size = UDim2.fromScale(0.28, 0.56),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Text = "★",
			TextColor3 = Style.Colors.Gold,
			Parent = gui,
		}, 2)
	end
	gui.Parent = head
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - t0
		if t > 1.6 or not gui.Parent then
			conn:Disconnect()
			gui:Destroy()
			return
		end
		local fade = math.clamp((1.6 - t) / 0.4, 0, 1)
		for i, star in stars do
			local a = t * 7 + i * (math.pi * 2 / 3)
			star.Position = UDim2.fromScale(0.5 + math.cos(a) * 0.38, 0.5 + math.sin(a) * 0.28)
			star.TextTransparency = 1 - fade
			star.Rotation = t * 240
			;(star:FindFirstChildOfClass("UIStroke") :: UIStroke).Transparency = 1 - fade
		end
	end)
end

local function hitFlash(victim: Model)
	local highlight = Style.new("Highlight", {
		FillColor = Color3.new(1, 1, 1),
		FillTransparency = 0.05,
		OutlineTransparency = 1,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		Adornee = victim,
		Parent = victim,
	})
	task.delay(Config.HitStopSeconds, function()
		Motion.target(highlight, 1, 4, { FillTransparency = 1 })
	end)
	task.delay(0.6, function()
		highlight:Destroy()
	end)
end

local function distanceToLocal(character: Model): number
	local mine = localPlayer.Character
	local a = mine and mine:FindFirstChild("HumanoidRootPart") :: BasePart?
	local b = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not a or not b then
		return math.huge
	end
	return (a.Position - b.Position).Magnitude
end

------------------------------------------------------------------------------------------------
-- Sequences
------------------------------------------------------------------------------------------------
local function pump(character: Model, beat: number)
	bubble(character, Style.Colors.Card, "?", true)
	-- Bubble text should be navy on the white bubble
	local gui = bubbles[character]
	local label = gui and gui:FindFirstChildWhichIsA("TextLabel", true)
	if label then
		label.TextColor3 = Style.Navy
		local s = label:FindFirstChildOfClass("UIStroke")
		if s then
			s.Color = Style.White
		end
	end
	for _ = 1, 3 do
		pose(character, "RightArm", Vector3.new(105, 0, 4), 0.7, 6.5)
		pose(character, "Neck", Vector3.new(4, 0, 0), 0.8, 5)
		task.wait(beat * 0.45)
		pose(character, "RightArm", Vector3.new(48, 0, 0), 0.75, 7)
		pose(character, "Neck", Vector3.new(-6, 0, 0), 0.8, 5)
		task.wait(beat * 0.55)
	end
	-- SHOOT: snap out with a little overshoot.
	pose(character, "RightArm", Vector3.new(88, 0, 0), 0.55, 8)
	pose(character, "Neck", Vector3.zero, 0.8, 4)
end

-- shown = { Text, Color } from Trends.display; Color names a Style.Colors entry.
local function reveal(character: Model, shown: { Text: string, Color: string }?)
	pose(character, "RightArm", Vector3.new(88, 0, 0), 0.55, 8)
	if shown then
		bubble(character, Style.Colors[shown.Color] or Style.Colors.Card, shown.Text, false)
	end
end

local function swing(attacker: Model, windup: number, strike: number)
	-- Anticipation: torso counter-turns back while the pan goes up and over (Euler path passes overhead).
	pose(attacker, "Waist", Vector3.new(14, -14, 0), 0.8, 2.2 / windup)
	pose(attacker, "RightArm", Vector3.new(205, 0, -8), 0.78, 2.4 / windup)
	pose(attacker, "Neck", Vector3.new(6, 8, 0), 0.8, 3)
	task.wait(windup)
	-- Strike: fast, accelerating chop with the torso leading.
	pose(attacker, "RightArm", Vector3.new(100, 0, 0), 0.62, 1.5 / strike)
	pose(attacker, "Waist", Vector3.new(-22, 10, 0), 0.7, 1.2 / strike)
	pose(attacker, "Neck", Vector3.new(-8, 0, 0), 0.8, 6)
end

local function laugh(attacker: Model)
	-- Follow-through then lean back laughing, like the reference video.
	pose(attacker, "RightArm", Vector3.new(50, 0, 6), 0.5, 3)
	pose(attacker, "Neck", Vector3.new(16, 0, 0), 0.6, 3)
	for i = 1, 5 do
		pose(attacker, "Waist", Vector3.new(if i % 2 == 0 then 12 else 20, 0, 0), 0.6, 6)
		task.wait(0.16)
	end
	pose(attacker, "Waist", Vector3.new(10, 0, 0), 0.8, 3)
	task.wait(0.35)
	rest(attacker, 2.5)
end

local function ouch(victim: Model)
	-- Head snaps forward with a wobble, then both hands clutch the back of the head.
	pose(victim, "Neck", Vector3.new(-40, 0, 0), 0.35, 9)
	pose(victim, "Waist", Vector3.new(-12, 0, 0), 0.6, 6)
	task.wait(0.14)
	pose(victim, "RightArm", Vector3.new(160, 0, -28), 0.7, 5)
	pose(victim, "LeftArm", Vector3.new(160, 0, 28), 0.7, 5)
	pose(victim, "Neck", Vector3.new(-22, 0, 0), 0.6, 4)
	task.wait(1.0)
	rest(victim, 2.2)
end

local function impact(victim: Model, attacker: Model)
	-- Hit-stop: freeze both bodies on the contact pose for a few frames.
	freeze(attacker, Config.HitStopSeconds)
	freeze(victim, Config.HitStopSeconds)
	hitFlash(victim)
	comicBurst(victim)

	local me = localPlayer.Character
	if me == victim then
		CameraShake.shake({ Rotation = 2.4, Position = 0.25, FadeOut = 0.5 })
	elseif me == attacker then
		CameraShake.shake({ Rotation = 1.4, Position = 0.12, FadeOut = 0.35 })
	else
		local d = distanceToLocal(victim)
		if d < 35 then
			CameraShake.shake({ Rotation = 0.9 * (1 - d / 35), Position = 0.06, FadeOut = 0.3 })
		end
	end

	task.delay(Config.HitStopSeconds, function()
		dizzyStars(victim)
		task.spawn(ouch, victim)
		task.spawn(laugh, attacker)
	end)
end

function MatchFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any, d: any)
		if kind == "Pump" then
			for _, character in a do
				task.spawn(pump, character, b)
			end
		elseif kind == "Think" then
			-- Bobbing bubble over each player: the roulette while it spins, then the trend being played.
			for _, character in a do
				bubble(character, c, b, true)
			end
		elseif kind == "Reveal" then
			for i, character in a do
				reveal(character, b and b[i])
			end
		elseif kind == "Rest" then
			for _, character in a do
				clearBubble(character)
				rest(character)
			end
		elseif kind == "Swing" then
			task.spawn(swing, a, c, d)
		elseif kind == "Impact" then
			impact(a, b)
			MatchFx.Impact:Fire(a, b)
		end
	end)
end

return MatchFx
