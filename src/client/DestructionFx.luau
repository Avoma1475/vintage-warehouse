-- Extra destruction effects, layered on top of GoreFx's shockwave/dust/rubble. Driven by the server's
-- "Break" event (Fx remote): character, at, material kind, strength 0-1, through?, normal, velocity,
-- wall colour. Per material:
--   * a stylized dust blast (PuffFx): streaks that slow into billowing puffs, then break up
--   * grit and dust trickling down from the top edge of the hole after the hit (stone, wood)
--   * sparks off stone, glints off glass, leaves fluttering down from hedges, sawdust off wood
--   * a short light flash that lights up the wall
--   * dust streaming off the body and a glowing white speed streak as it bursts through
-- All particles, textures built into Roblox; everything cleans itself up.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local PuffFx = require(script.Parent.PuffFx)
local Surroundings = require(script.Parent.Surroundings)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local DestructionFx = {}

local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local SQUARE = "rbxasset://textures/particles/SquareParticle.png"
local SPARK = "rbxasset://textures/particles/fire_sparks_main.dds"
local GLINT = "rbxasset://textures/particles/sparkles_main.dds"
local LEAF = Color3.fromRGB(70, 120, 50)
local SAWDUST = Color3.fromRGB(196, 160, 112)
-- How much dust each material throws up (plaster and stone a lot, wood mostly sawdust, a hedge a
-- little earth, glass none). Sets the dust's colour mix and how big the cloud is.
local DUSTY: { [string]: number } = { Stone = 1, Default = 1.1, Wood = 0.55, Chair = 0.5, Foliage = 0.15, Glass = 0 }
local EARTH = Color3.fromRGB(112, 98, 72)

-- One dust colour for everything that broke, weighted by how dusty each material is, and how much
-- dust there is in all (0 = none, e.g. a bare window).
local function dustOf(kind: string, color: Color3, mix: { [string]: Color3 }): (Color3, number)
	local total, r, g, b = 0, 0, 0, 0
	local function add(what: string, c: Color3)
		local w = DUSTY[what] or 1
		if what == "Wood" or what == "Chair" then
			c = c:Lerp(SAWDUST, 0.5)
		elseif what == "Foliage" then
			c = c:Lerp(EARTH, 0.6)
		end
		total += w
		r += c.R * w
		g += c.G * w
		b += c.B * w
	end
	add(kind, color)
	for other, otherColor in mix do
		if other ~= kind then
			add(other, otherColor)
		end
	end
	if total < 0.05 then
		return color, 0
	end
	return Color3.new(r / total, g / total, b / total), math.min(total, 1.6)
end
local REACH = 250 -- studs from the camera; further away than this, skip the extras

local function seq(a: number, b: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(1, b) })
end

-- An attachment at `at` whose up axis is `up` (emitters spray along up), removed after `life`.
local function spot(at: Vector3, up: Vector3, life: number): Attachment
	local u = if up.Magnitude > 0.01 then up.Unit else Vector3.yAxis
	local side = if math.abs(u.Y) < 0.95 then u:Cross(Vector3.yAxis).Unit else Vector3.xAxis
	local a = Instance.new("Attachment")
	a.WorldCFrame = CFrame.fromMatrix(at, side, u)
	a.Parent = workspace.Terrain
	Debris:AddItem(a, life)
	return a
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

-- Runs an emitter at `rate` for `seconds`, tapering off, then stops it (particles finish on their own).
local function stream(e: ParticleEmitter, rate: number, seconds: number)
	e.Rate = rate
	local steps = 5
	for i = 1, steps do
		task.delay(seconds * i / steps, function()
			if e.Parent then
				e.Rate = if i == steps then 0 else rate * (1 - i / steps)
			end
		end)
	end
end

-- Stylized dust blast (PuffFx): streaks that slow into billowing puffs, then break up.

-- Grit and fine dust trickling from the top edge of the hole for a few seconds.
local function crumble(at: Vector3, normal: Vector3, color: Color3, radius: number)
	local lip = at + Vector3.yAxis * radius * 0.85 + normal * 0.3
	local a = spot(lip, -Vector3.yAxis, 5)
	local grit = emitter(a, {
		Texture = SQUARE,
		Color = ColorSequence.new(color:Lerp(Color3.new(0, 0, 0), 0.15)),
		Size = NumberSequence.new(0.12),
		Lifetime = NumberRange.new(0.8, 1.3),
		Speed = NumberRange.new(0, 1.5),
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.5, 0),
		SpreadAngle = Vector2.new(25, 25),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-200, 200),
	})
	local fine = emitter(a, {
		Texture = SMOKE,
		Color = ColorSequence.new(color:Lerp(Color3.new(1, 1, 1), 0.4)),
		Size = seq(0.4, 1.4),
		Transparency = seq(0.78, 1),
		Lifetime = NumberRange.new(0.9, 1.4),
		Speed = NumberRange.new(0.5, 2),
		Acceleration = Vector3.new(0, -4, 0),
		SpreadAngle = Vector2.new(20, 20),
	})
	stream(grit, 7, 1.8)
	stream(fine, 3, 1.8)
end

-- One-shot spray along `dir`.
local function spray(at: Vector3, dir: Vector3, life: number, count: number, props: { [string]: any })
	local e = emitter(spot(at, dir, life), props)
	e:Emit(count)
end

local function sparks(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 1.5, math.floor(5 + 7 * k), {
		Texture = SPARK,
		LightEmission = 1,
		Color = ColorSequence.new(Color3.fromRGB(255, 236, 190), Color3.fromRGB(255, 140, 60)),
		Size = seq(0.2, 0),
		Lifetime = NumberRange.new(0.15, 0.4),
		Speed = NumberRange.new(25, 55),
		Drag = 3,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.4, 0),
		SpreadAngle = Vector2.new(60, 60),
	})
end

local function glints(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 2, math.floor(8 + 8 * k), {
		Texture = GLINT,
		LightEmission = 1,
		Color = ColorSequence.new(Color3.fromRGB(220, 240, 255)),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.3),
			NumberSequenceKeypoint.new(0.5, 0.15),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Lifetime = NumberRange.new(0.5, 1.1),
		Speed = NumberRange.new(10, 28),
		Drag = 2,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.25, 0),
		SpreadAngle = Vector2.new(75, 75),
		RotSpeed = NumberRange.new(-180, 180),
	})
end

local function leaves(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 4, math.floor(10 + 10 * k), {
		Texture = SQUARE,
		Color = ColorSequence.new(LEAF, LEAF:Lerp(Color3.fromRGB(150, 160, 60), 0.5)),
		Size = NumberSequence.new(0.22),
		Lifetime = NumberRange.new(1.6, 2.8),
		Speed = NumberRange.new(6, 16),
		Drag = 2.5, -- light: they flutter down slowly
		Acceleration = Vector3.new(0, -5, 0),
		SpreadAngle = Vector2.new(80, 80),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-260, 260),
	})
end

local function sawdust(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 2.5, math.floor(8 + 8 * k), {
		Texture = SQUARE,
		Color = ColorSequence.new(SAWDUST),
		Size = seq(0.15, 0.06),
		Lifetime = NumberRange.new(0.7, 1.4),
		Speed = NumberRange.new(10, 24),
		Drag = 2,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.35, 0),
		SpreadAngle = Vector2.new(65, 65),
		RotSpeed = NumberRange.new(-300, 300),
	})
end

-- A quick light that lights up the wall and fades. Fits the setting: barely there in bright daylight,
-- stronger in a dark room or at night, where it actually would light the place up.
local function flash(at: Vector3, normal: Vector3, color: Color3, k: number)
	local dark = Surroundings.at(at + normal).Dark
	local a = spot(at + normal * 2, normal, 0.5)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = (10 + 6 * k) * (0.8 + 0.5 * dark)
	light.Brightness = (1.5 + 1.5 * k) * (0.35 + 1.1 * dark)
	light.Shadows = false
	light.Parent = a
	TweenService:Create(light, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
	}):Play()
end

-- Dust streaming off the body for a moment after it bursts out of the wall.
local function bodyTrail(character: Model, color: Color3)
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	if not torso or not torso:IsA("BasePart") then
		return
	end
	local a = Instance.new("Attachment")
	a.Parent = torso
	Debris:AddItem(a, 2.5)
	local dust = color:Lerp(Color3.new(1, 1, 1), 0.25)
	local e = emitter(a, {
		Texture = SMOKE,
		Color = ColorSequence.new(dust),
		Size = seq(0.8, 2.2),
		Transparency = seq(0.75, 1),
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(0, 1),
		Drag = 2,
		SpreadAngle = Vector2.new(180, 180),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-40, 40),
	})
	stream(e, 14, 0.5)
end

-- A glowing white streak along the body's path as it bursts through (the manga "light slash"), with
-- two thin speed lines beside it. Trails on the torso, switched off after a moment.
local function speedStreak(character: Model)
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	if not torso or not torso:IsA("BasePart") then
		return
	end
	local made: { Instance } = {}
	local function trail(offset: Vector3, half: number, life: number, alpha: number)
		local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
		a0.Position = offset + Vector3.new(0, half, 0)
		a1.Position = offset - Vector3.new(0, half, 0)
		a0.Parent, a1.Parent = torso, torso
		local t = Instance.new("Trail")
		t.Attachment0, t.Attachment1 = a0, a1
		t.FaceCamera = true
		t.LightEmission = 1
		t.Brightness = 2
		t.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(255, 244, 220))
		t.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, alpha),
			NumberSequenceKeypoint.new(1, 1),
		})
		t.WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
		t.Lifetime = life
		t.MinLength = 0.05
		t.Parent = torso
		table.insert(made, a0)
		table.insert(made, a1)
		table.insert(made, t)
		return t
	end
	local trails = {
		trail(Vector3.zero, 0.9, 0.22, 0.3),
		trail(Vector3.new(1.6, 0.4, 0), 0.06, 0.32, 0.55),
		trail(Vector3.new(-1.5, -0.5, 0), 0.06, 0.28, 0.6),
	}
	task.delay(0.55, function()
		for _, t in trails do
			t.Enabled = false
		end
		task.delay(0.4, function()
			for _, inst in made do
				inst:Destroy()
			end
		end)
	end)
end

-- One set of extras per spot: a punch-through breaks several blocks, and its approach and slam can
-- both report the same wall.
local recent: { { At: Vector3, Time: number } } = {}
local function fresh(at: Vector3): boolean
	local now = os.clock()
	for i = #recent, 1, -1 do
		local r = recent[i]
		if now - r.Time > 0.15 then
			table.remove(recent, i)
		elseif (r.At - at).Magnitude < 6 then
			return false
		end
	end
	table.insert(recent, { At = at, Time = now })
	return true
end

local DEFAULT_COLOR = {
	Stone = Color3.fromRGB(175, 168, 158),
	Wood = Color3.fromRGB(150, 112, 78),
	Glass = Color3.fromRGB(200, 225, 235),
	Foliage = LEAF,
	Chair = Color3.fromRGB(150, 112, 78),
	Default = Color3.fromRGB(190, 182, 170),
}

-- The server's list of other materials broken in the same smash ({ [kind] = colour }), checked.
local function cleanMix(raw: any): { [string]: Color3 }
	local mix = {}
	if type(raw) == "table" then
		for kind, color in raw do
			if type(kind) == "string" and typeof(color) == "Color3" then
				mix[kind] = color
			end
		end
	end
	return mix
end

local function play(
	character: Model?,
	at: Vector3,
	kind: string,
	k: number,
	through: boolean,
	normal: Vector3,
	velocity: Vector3,
	color: Color3,
	mix: { [string]: Color3 }
)
	local V = Config.Voxel
	-- Bits fly out of the wall face, biased the way the body was going on a smash-through.
	local dir = if through and velocity.Magnitude > 1 then velocity.Unit else normal
	if not through and velocity.Magnitude > 1 then
		-- A skimming dent sprays its dust on along the wall, the way the body was sliding.
		local skim = velocity - normal * velocity:Dot(normal)
		if skim.Magnitude > 1 then
			local ratio = math.min(skim.Magnitude / math.max(-velocity:Dot(normal), 10), 1.5)
			dir = (normal + skim.Unit * ratio * 0.6).Unit
		end
	end
	local radius = if through then V.PunchRadius + V.PunchGrow * k else V.MinRadius + (V.MaxRadius - V.MinRadius) * k
	-- The other materials smashed along with it (a window with its frame, the wall around a door):
	-- each adds its own touch, lighter than the main one.
	for other in mix do
		if other == kind then
			continue
		end
		if other == "Glass" then
			glints(at, dir, k * 0.6)
		elseif other == "Wood" then
			sawdust(at, dir, k * 0.6)
		elseif other == "Foliage" then
			leaves(at, dir, k * 0.6)
		end
	end
	-- One dust blast for the lot, coloured and sized by what actually broke and how big the hole is.
	-- How much dust follows the force of the blow: a light hit throws none, a hard one a big cloud, and
	-- a chair needs a real smash before it gives any.
	local dust, amount = dustOf(kind, color, mix)
	local force = if kind == "Chair" then (k - 0.4) / 0.6 else (k - 0.05) / 0.5
	amount *= math.clamp(force, 0, 1.4)
	if amount > 0.1 then
		PuffFx.blast(at, dir, normal, dust, k, through, radius, amount)
	end
	-- Dents get a light touch; the full set is saved for smashing right through.
	if kind == "Glass" then
		glints(at, dir, k)
		if through then
			flash(at, normal, Color3.fromRGB(210, 235, 255), k)
		end
	elseif kind == "Foliage" then
		leaves(at, if through then dir else normal, k)
	elseif kind == "Wood" or kind == "Chair" then
		if kind ~= "Chair" or k > 0.4 then
			sawdust(at, dir, k)
		end
		if kind == "Wood" and through then
			crumble(at, normal, color, radius)
			flash(at, normal, Color3.fromRGB(255, 225, 180), k)
		end
	else -- Stone, Default
		if through then
			crumble(at, normal, color, radius)
			sparks(at, dir, k)
			flash(at, normal, Color3.fromRGB(255, 225, 180), k)
		end
	end
	if through and character then
		speedStreak(character)
		if kind ~= "Glass" and kind ~= "Foliage" then
			bodyTrail(character, color)
		end
	end
end

function DestructionFx.start()
	Fx.OnClientEvent:Connect(
		function(kind: string, character, at, material, strength, through, normal, velocity, color, mix)
			if kind ~= "Break" or typeof(at) ~= "Vector3" or type(material) ~= "string" then
				return
			end
			if (workspace.CurrentCamera.CFrame.Position - at).Magnitude > REACH or not fresh(at) then
				return
			end
			play(
				if typeof(character) == "Instance" and character:IsA("Model") then character else nil,
				at,
				material,
				if type(strength) == "number" then math.clamp(strength, 0, 1) else 0.5,
				through == true,
				if typeof(normal) == "Vector3" then normal else Vector3.yAxis,
				if typeof(velocity) == "Vector3" then velocity else Vector3.zero,
				if typeof(color) == "Color3" then color else DEFAULT_COLOR[material] or DEFAULT_COLOR.Default,
				cleanMix(mix)
			)
		end
	)
end

return DestructionFx
