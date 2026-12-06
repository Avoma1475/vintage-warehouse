-- Everything players see happen to the bodies at a station, on every client:
--   * spring-driven poses layered over the sit animation (fist pumps, the throw, wind-up, chop,
--     follow-through, laughing, head-clutch), with anticipation/hold/settle timing from the
--     Animation Deep Dive notes and a hit-stop freeze on contact
--   * thinking "?" bubbles, the thrown-hand bubbles, dizzy stars, a white hit
--     flash and camera shake.
--   * HARD / LAUNCH extras: shockwave, sparks, impact sound, and for anyone close a manga-style
--     impact frame (white flash + speed lines) and a colour punch.
--   * the local player's side of the ragdoll (their own client runs their humanoid state).
local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Spring = require(Shared.Spring)
local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)
local CameraShake = require(script.Parent.CameraShake)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local Fx: RemoteEvent = Remotes:WaitForChild("Fx")
local MatchRemote: RemoteEvent = Remotes:WaitForChild("Match")
local localPlayer = Players.LocalPlayer

local MatchFx = {}
MatchFx.Impact = Instance.new("BindableEvent") -- (victim, attacker, tier)
MatchFx.Whiff = Instance.new("BindableEvent") -- (victim, attacker)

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
	RightElbow = { "RightLowerArm", "RightElbow" },
	LeftElbow = { "LeftLowerArm", "LeftElbow" },
}
-- Legs and hips can be posed too (the final-victory strut), but they stay out of JOINTS: TrendActs
-- only poses names in JOINTS, so seated dancers keep their legs still.
local ALL_JOINTS = table.clone(JOINTS)
ALL_JOINTS.RightHip = { "RightUpperLeg", "RightHip" }
ALL_JOINTS.LeftHip = { "LeftUpperLeg", "LeftHip" }
ALL_JOINTS.RightKnee = { "RightLowerLeg", "RightKnee" }
ALL_JOINTS.LeftKnee = { "LeftLowerLeg", "LeftKnee" }
ALL_JOINTS.Root = { "LowerTorso", "Root" }

local function joint(character: Model?, which: string): Joint?
	if not character then
		return nil
	end
	local spec = ALL_JOINTS[which]
	if not spec then
		return nil
	end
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
	for which in ALL_JOINTS do
		local j = joint(character, which)
		local state = j and poses[j]
		if state then
			state.FrozenUntil = until_
			state.V = { 0, 0, 0 }
		end
	end
end

local function rest(character: Model?, freq: number?)
	for which in ALL_JOINTS do
		pose(character, which, Vector3.zero, 0.85, freq or 3)
	end
end

-- Shared with TrendActs, which drives the same spring poses while players act out a trend.
MatchFx.JOINTS = JOINTS
MatchFx.pose = pose
MatchFx.rest = rest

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
		-- Fuzzy compare: reading Transform back can differ from what was written by float rounding.
		-- An exact == then misses, the offset gets stacked onto itself every frame and an unanimated
		-- body (a standing bot) spins its limbs around.
		local unchanged = state.LastSet ~= nil and transform:FuzzyEq(state.LastSet, 1e-3)
		local raw = if unchanged then state.Raw or CFrame.identity else transform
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
			(star:FindFirstChildOfClass("UIStroke") :: UIStroke).Transparency = 1 - fade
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
-- The loser waiting for the pan: leans back, chin tucked, both hands up in front of their face,
-- trembling and shaking their head no, with a begging bubble. Runs until stopCower.
local cowering: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local cowerCount = 0

local function cower(victim: Model)
	cowerCount += 1
	local my = cowerCount
	cowering[victim] = my
	bubble(victim, Style.Colors.Card, "🙏", true)
	pose(victim, "Waist", Vector3.new(14, 0, 0), 0.7, 5)
	task.spawn(function()
		local t0 = os.clock()
		while cowering[victim] == my and victim.Parent do
			local t = os.clock() - t0
			local tremble = math.sin(t * 38) * 4
			-- Upper arms forward and in, forearms folded up so the hands cover the face.
			pose(victim, "RightArm", Vector3.new(100 + tremble, 0, -28), 0.6, 12)
			pose(victim, "LeftArm", Vector3.new(100 - tremble, 0, 28), 0.6, 12)
			pose(victim, "RightElbow", Vector3.new(75, 0, 0), 0.7, 10)
			pose(victim, "LeftElbow", Vector3.new(75, 0, 0), 0.7, 10)
			pose(victim, "Neck", Vector3.new(-20 + tremble * 0.5, math.sin(t * 6) * 12, 0), 0.6, 10)
			task.wait(1 / 30)
		end
	end)
end

local function stopCower(character: Model)
	if cowering[character] then
		cowering[character] = nil
		pose(character, "RightElbow", Vector3.zero, 0.8, 5)
		pose(character, "LeftElbow", Vector3.zero, 0.8, 5)
	end
end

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

-- Wind-up size grows with the tier: bigger hit = bigger tell (Animation Deep Dive rule).
local SWING = {
	Bad = { Arm = 150, Waist = Vector3.new(6, -6, 0), Strike = 118 },
	Normal = { Arm = 205, Waist = Vector3.new(14, -14, 0), Strike = 100 },
	Hard = { Arm = 218, Waist = Vector3.new(20, -22, 0), Strike = 92 },
	Launch = { Arm = 228, Waist = Vector3.new(26, -30, 0), Strike = 84 },
}

local function swing(attacker: Model, windup: number, strike: number, tier: string?)
	local spec = SWING[tier or "Normal"] or SWING.Normal
	-- Anticipation: torso counter-turns back while the pan goes up and over (Euler path passes overhead).
	pose(attacker, "Waist", spec.Waist, 0.8, 2.2 / windup)
	pose(attacker, "RightArm", Vector3.new(spec.Arm, 0, -8), 0.78, 2.4 / windup)
	pose(attacker, "LeftArm", Vector3.new(if tier == "Launch" then 60 else 20, 0, 10), 0.8, 2 / windup)
	pose(attacker, "Neck", Vector3.new(6, 8, 0), 0.8, 3)
	task.wait(windup)
	if tier == "Bad" then
		-- Lazy, slow swing that stops short.
		pose(attacker, "RightArm", Vector3.new(spec.Strike, 0, 0), 0.9, 0.9 / strike)
		pose(attacker, "Waist", Vector3.new(-6, 4, 0), 0.9, 0.8 / strike)
		pose(attacker, "LeftArm", Vector3.zero, 0.9, 3)
		return
	end
	-- Strike: fast, accelerating chop with the torso leading.
	pose(attacker, "RightArm", Vector3.new(spec.Strike, 0, 0), 0.62, 1.5 / strike)
	pose(attacker, "Waist", Vector3.new(-22 - (spec.Arm - 205) * 0.4, 10, 0), 0.7, 1.2 / strike)
	pose(attacker, "LeftArm", Vector3.new(0, 0, 16), 0.7, 6)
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

-- A hard slap that doesn't launch anyone (infinite-hits dev mode): the head whips round, the body
-- jolts back and the arms fly up, then they clutch their head like a light hit.
local function slapped(victim: Model, big: boolean)
	local side = if math.random() < 0.5 then -1 else 1
	local k = if big then 1.4 else 1
	pose(victim, "Neck", Vector3.new(-30 * k, 62 * k * side, 18 * k * side), 0.3, 11)
	pose(victim, "Waist", Vector3.new(-22 * k, 14 * k * side, 10 * k * side), 0.4, 9)
	pose(victim, "RightArm", Vector3.new(120, 0, -50 * k), 0.4, 9)
	pose(victim, "LeftArm", Vector3.new(120, 0, 50 * k), 0.4, 9)
	task.wait(0.22)
	ouch(victim)
end

-- Speed-line trail behind a launched body.
local function launchTrail(victim: Model)
	local torso = victim:FindFirstChild("UpperTorso") or victim:FindFirstChild("Torso")
	if not torso then
		return
	end
	local a0 = Style.new("Attachment", { Position = Vector3.new(0, 0.9, 0), Parent = torso })
	local a1 = Style.new("Attachment", { Position = Vector3.new(0, -0.9, 0), Parent = torso })
	local trail = Style.new("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Lifetime = 0.35,
		MinLength = 0.05,
		FaceCamera = true,
		LightEmission = 0.6,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Style.Colors.Gold),
		Transparency = NumberSequence.new(0.15, 1),
		WidthScale = NumberSequence.new(1, 0),
		Parent = torso,
	})
	task.delay(2.4, function()
		trail.Enabled = false
		task.wait(0.4)
		trail:Destroy()
		a0:Destroy()
		a1:Destroy()
	end)
end

------------------------------------------------------------------------------------------------
-- Big-hit extras (HARD and LAUNCH)
------------------------------------------------------------------------------------------------
local BIG_HIT = {
	Hard = {
		Ring = 12,
		Sparks = 28,
		Flash = 0.55, -- starting transparency of the white flash (lower = brighter)
		Lines = 0,
		Punch = 0.6, -- colour punch strength
		Sounds = { { "rbxasset://sounds/ouch.ogg", 0.9 } },
	},
	Launch = {
		Ring = 24,
		Sparks = 60,
		Flash = 0.15,
		Lines = 34,
		Punch = 1,
		Sounds = { { "rbxasset://sounds/impact_explosion_03.mp3", 0.8 }, { "rbxasset://sounds/ouch.ogg", 1 } },
	},
	-- Full-bar LAUNCH: everything turned up, plus a second shockwave.
	Max = {
		Ring = 40,
		Sparks = 120,
		Flash = 0,
		Lines = 60,
		Punch = 1.5,
		Sounds = {
			{ "rbxasset://sounds/impact_explosion_03.mp3", 1 },
			{ "rbxasset://sounds/impact_explosion_03.mp3", 0.6 },
			{ "rbxasset://sounds/ouch.ogg", 1 },
		},
	},
}
local CLOSE_ENOUGH = 45 -- studs: screen effects for anyone this close (players always get them)

-- Runs fn(alpha) every frame for `seconds`, alpha going 0 -> 1, then calls done.
local function animate(seconds: number, fn: (number) -> (), done: (() -> ())?)
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local alpha = math.clamp((os.clock() - t0) / seconds, 0, 1)
		fn(alpha)
		if alpha >= 1 then
			conn:Disconnect()
			if done then
				done()
			end
		end
	end)
end

local function fxPart(props: { [string]: any }): BasePart
	local part = Style.new("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
	})
	for k, v in props do
		(part :: any)[k] = v
	end
	part.Parent = workspace
	return part
end

-- Expanding force-field bubble plus a flat neon ring along the ground.
local function shockwave(position: Vector3, size: number)
	local dome = fxPart({
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.ForceField,
		Color = Color3.fromRGB(255, 230, 160),
		Size = Vector3.one,
		Position = position,
	})
	local ring = fxPart({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 250, 235),
		Size = Vector3.new(0.15, 1, 1),
		CFrame = CFrame.new(position.X, position.Y - 1.5, position.Z) * CFrame.Angles(0, 0, math.rad(90)),
		Transparency = 0.2,
	})
	animate(0.45, function(alpha)
		local eased = 1 - (1 - alpha) ^ 3
		dome.Size = Vector3.one * (1 + eased * size)
		dome.Transparency = alpha
		local d = 1 + eased * size * 1.6
		ring.Size = Vector3.new(0.15, d, d)
		ring.Transparency = 0.2 + 0.8 * alpha
	end, function()
		dome:Destroy()
		ring:Destroy()
	end)
end

local function sparks(position: Vector3, count: number)
	local part = fxPart({ Transparency = 1, Size = Vector3.one, Position = position })
	local emitter = Style.new("ParticleEmitter", {
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
		Color = ColorSequence.new(Color3.fromRGB(255, 236, 140), Color3.fromRGB(255, 120, 40)),
		LightEmission = 1,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) }),
		Lifetime = NumberRange.new(0.3, 0.65),
		Speed = NumberRange.new(28, 55),
		Drag = 5,
		SpreadAngle = Vector2.new(180, 180),
		Rate = 0,
		Parent = part,
	})
	emitter:Emit(count)
	Debris:AddItem(part, 1)
end

local function sound(position: Vector3, id: string, volume: number)
	local part = fxPart({ Transparency = 1, Size = Vector3.one, Position = position })
	local s = Style.new("Sound", {
		SoundId = id,
		Volume = volume,
		RollOffMaxDistance = 140,
		PlaybackSpeed = 0.95 + math.random() * 0.1,
		Parent = part,
	})
	s:Play()
	Debris:AddItem(part, 4)
end

-- Manga impact frame: white flash with black speed lines rushing out from the middle.
local impactGui: ScreenGui? = nil
local function impactFrame(flash: number, lineCount: number)
	if not impactGui or not impactGui.Parent then
		impactGui = Style.new("ScreenGui", {
			Name = "ImpactFrame",
			IgnoreGuiInset = true,
			ResetOnSpawn = false,
			DisplayOrder = 50,
			Parent = localPlayer:WaitForChild("PlayerGui"),
		})
	end
	local gui = impactGui :: ScreenGui
	local white = Style.new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = flash,
		BorderSizePixel = 0,
		Parent = gui,
	})
	local view = workspace.CurrentCamera.ViewportSize
	local reach = math.max(view.X, view.Y)
	local lines = {}
	for i = 1, lineCount do
		local angle = (i / lineCount) * math.pi * 2 + (math.random() - 0.5) * 0.15
		local inner = reach * (0.22 + math.random() * 0.12)
		local outer = reach * 0.85
		local mid = (inner + outer) / 2
		lines[i] = Style.new("Frame", {
			Size = UDim2.fromOffset(math.random(2, 7), outer - inner),
			Position = UDim2.new(0.5, math.cos(angle) * mid, 0.5, math.sin(angle) * mid),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = math.deg(angle) + 90,
			BackgroundColor3 = Style.Navy,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			Parent = gui,
		})
	end
	animate(0.3, function(alpha)
		white.BackgroundTransparency = flash + (1 - flash) * alpha
		for _, line in lines do
			line.BackgroundTransparency = 0.1 + 0.9 * alpha
		end
	end, function()
		white:Destroy()
		for _, line in lines do
			line:Destroy()
		end
	end)
end

-- Saturation/contrast kick on the map's ColorCorrection that eases back.
local punchToken = 0
local punchBase: { Saturation: number, Contrast: number, TintColor: Color3 }? = nil
local function colorPunch(strength: number)
	local cc = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if not cc then
		return
	end
	punchBase = punchBase or { Saturation = cc.Saturation, Contrast = cc.Contrast, TintColor = cc.TintColor }
	local base = punchBase :: { Saturation: number, Contrast: number, TintColor: Color3 }
	punchToken += 1
	local my = punchToken
	local hot = Color3.fromRGB(255, 226, 196)
	animate(0.6, function(alpha)
		if punchToken ~= my then
			return
		end
		local k = (1 - alpha) ^ 2 * strength
		cc.Saturation = base.Saturation + 0.45 * k
		cc.Contrast = base.Contrast + 0.35 * k
		cc.TintColor = base.TintColor:Lerp(hot, k)
	end)
end

local function bigHit(victim: Model, attacker: Model, tier: string, isMax: boolean?)
	local spec = BIG_HIT[if isMax then "Max" else tier]
	local head = victim:FindFirstChild("Head") :: BasePart?
	if not spec or not head then
		return
	end
	local at = head.Position
	shockwave(at, spec.Ring)
	if isMax then
		task.delay(0.12, function()
			shockwave(at, spec.Ring * 1.6)
		end)
	end
	sparks(at, spec.Sparks)
	for _, entry in spec.Sounds do
		sound(at, entry[1], entry[2])
	end
	local me = localPlayer.Character
	if me == victim or me == attacker or distanceToLocal(victim) < CLOSE_ENOUGH then
		impactFrame(spec.Flash, spec.Lines)
		colorPunch(spec.Punch)
	end
end

------------------------------------------------------------------------------------------------
-- Local ragdoll: the server limps the body, but a player's humanoid state runs on their own client.
------------------------------------------------------------------------------------------------
local limp = false
local function localRagdoll(active: boolean)
	if active == limp then
		return
	end
	limp = active
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	-- While limp: no sitting in chairs you fly through, no standing back up on your own.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, not active)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp, not active)
	if active then
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	else
		humanoid.PlatformStand = false
		humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
	end
end

-- Hit-stop and shake per tier (shake shapes after RbxCameraShaker's Bump / Explosion presets).
local IMPACT = {
	Normal = { Stop = 0.07, Victim = { 2.4, 0.25, 0.5 }, Attacker = { 1.4, 0.12, 0.35 } },
	Hard = { Stop = 0.1, Victim = { 3.6, 0.4, 0.7 }, Attacker = { 2.2, 0.2, 0.5 } },
	Launch = { Stop = 0.13, Victim = { 5, 0.6, 0.9 }, Attacker = { 3.4, 0.35, 0.8 } },
	Max = { Stop = 0.13, Victim = { 7, 0.9, 1.2 }, Attacker = { 5, 0.6, 1 } },
}

local function impact(victim: Model, attacker: Model, tier: string?, isMax: boolean?)
	local t = tier or "Normal"
	local spec = IMPACT[if isMax then "Max" else t] or IMPACT.Normal
	stopCower(victim)
	clearBubble(victim)
	-- Hit-stop: freeze both bodies on the contact pose for a few frames.
	freeze(attacker, spec.Stop)
	freeze(victim, spec.Stop)
	hitFlash(victim)
	bigHit(victim, attacker, t, isMax)

	local me = localPlayer.Character
	local shake = if me == victim then spec.Victim elseif me == attacker then spec.Attacker else nil
	if shake then
		CameraShake.shake({ Rotation = shake[1], Position = shake[2], FadeOut = shake[3] })
	else
		local d = distanceToLocal(victim)
		if d < 45 then
			CameraShake.shake({ Rotation = spec.Attacker[1] * 0.7 * (1 - d / 45), Position = 0.06, FadeOut = 0.3 })
		end
	end

	task.delay(spec.Stop, function()
		task.spawn(laugh, attacker)
		if t == "Normal" then
			dizzyStars(victim)
			task.spawn(ouch, victim)
		else
			if t == "Hard" then
				dizzyStars(victim)
			else
				launchTrail(victim)
			end
			-- Still sitting there a moment later (not thrown): the slap itself has to show.
			task.delay(0.3, function()
				local humanoid = victim:FindFirstChildOfClass("Humanoid")
				if humanoid and not humanoid.PlatformStand then
					dizzyStars(victim)
					slapped(victim, t == "Launch")
				end
			end)
		end
	end)
end

-- The swing misses: the victim turns the tables and laughs, the attacker slumps.
local function whiff(victim: Model, attacker: Model)
	stopCower(victim)
	clearBubble(victim)
	pose(attacker, "RightArm", Vector3.new(30, 0, 6), 0.8, 3)
	pose(attacker, "Neck", Vector3.new(-28, 0, 0), 0.8, 3)
	pose(attacker, "Waist", Vector3.new(-10, 0, 0), 0.8, 3)
	task.delay(0.15, function()
		task.spawn(laugh, victim)
	end)
	task.delay(1.2, function()
		rest(attacker, 2.5)
	end)
end

function MatchFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any, d: any, e: any)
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
				stopCower(character)
				clearBubble(character)
				rest(character)
			end
		elseif kind == "Cower" then
			cower(a)
		elseif kind == "Swing" then
			task.spawn(swing, a, c, d, e)
		elseif kind == "Impact" then
			impact(a, b, c, d)
			MatchFx.Impact:Fire(a, b, c or "Normal", d == true)
		elseif kind == "Whiff" then
			whiff(a, b)
			MatchFx.Whiff:Fire(a, b)
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Ragdoll" then
			localRagdoll(data.active)
		elseif kind == "End" or kind == "Abort" then
			localRagdoll(false) -- never leave the player stuck limp if a match stops mid-ragdoll
		end
	end)
	-- A respawned character starts with every state enabled.
	localPlayer.CharacterAdded:Connect(function()
		limp = false
	end)
end

return MatchFx
